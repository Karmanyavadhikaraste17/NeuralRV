#!/usr/bin/env python3
"""
===============================================================================
NeuralRV UART loader (host side of sw/bootloader, protocol v2 with v1 fallback)
===============================================================================

  python tools/flash_uart.py COM3 build/blink/blink.bin
  python tools/flash_uart.py /dev/ttyUSB0 app.bin --addr 0x40000000 --baud 115200
  python tools/flash_uart.py --emit stream.bin app.bin      # no serial: dump the byte stream

Protocol v2 (sw/bootloader/boot_main.c, all integers little-endian):
  host   -> "NRV2"                                    magic
  target -> 'R' '2'                                   ready, protocol version
  host   -> load_addr u32, size u32, crc32 u32, flags u32 (bit0 = jump after load)
  target -> 'H' (header accepted) | 'E' code          code: 1 = size, 2 = address
  host   -> payload in 64-byte chunks; after each chunk target -> 'K'
  target -> 'C' crc32(u32 as computed) then 'O' (match) | 'X' (mismatch)
  target    jumps to load_addr if flags.bit0 and CRC matched

Protocol v1 (original BootROM, still accepted by the v2 bootloader):
  host -> EF BE AD DE, size u32, raw payload (256-byte chunks, 10 ms pacing);
  target streams it to 0x4000_0000 and jumps there. No acknowledgement.

NOTE (current RTL): the CPU fetches instructions only from its private IMEM, which
is not writable over the bus, so a UART-loaded program cannot be executed yet.
Use `make flash-jtag` (sdk/tools/flash_jtag.py) until the RTL provides a writable
instruction memory. The v2 transfer itself (ack + CRC) is verified in simulation.
===============================================================================
"""

import argparse
import binascii
import struct
import sys
import time
from pathlib import Path

MAGIC_V1 = bytes([0xEF, 0xBE, 0xAD, 0xDE])
MAGIC_V2 = b"NRV2"
CHUNK_V2 = 64
FLAG_JUMP = 1


def progress(done, total, t0):
    pct = 100.0 * done / max(1, total)
    rate = done / max(1e-3, time.time() - t0) / 1024.0
    bar = "#" * int(pct / 4)
    sys.stdout.write(f"\r    [{bar:<25}] {pct:5.1f}%  {done}/{total} B  {rate:5.1f} KiB/s")
    sys.stdout.flush()


def v2_stream(payload, addr, jump):
    """Byte stream a v2 host sends (used by --emit for simulation)."""
    crc = binascii.crc32(payload) & 0xFFFFFFFF
    hdr = struct.pack("<IIII", addr, len(payload), crc, FLAG_JUMP if jump else 0)
    return MAGIC_V2 + hdr + payload


def expect(ser, want, what, timeout):
    ser.timeout = timeout
    got = ser.read(len(want))
    if got != want:
        raise IOError(f"expected {want!r} ({what}), got {got!r}")


def flash_v2(ser, payload, addr, jump, verbose):
    ser.reset_input_buffer()
    ser.write(MAGIC_V2)
    ser.timeout = 1.0
    banner = b""
    t_end = time.time() + 2.0
    while time.time() < t_end:              # skip any banner text until 'R' '2'
        c = ser.read(1)
        if not c:
            continue
        banner += c
        if banner.endswith(b"R2"):
            break
    else:
        return None                         # no v2 bootloader answered
    if verbose and len(banner) > 2:
        print("[*] target says:", banner[:-2].decode(errors="replace").strip())
    crc = binascii.crc32(payload) & 0xFFFFFFFF
    ser.write(struct.pack("<IIII", addr, len(payload), crc, FLAG_JUMP if jump else 0))
    ser.timeout = 2.0
    r = ser.read(1)
    if r != b"H":
        code = ser.read(1)
        raise IOError(f"header rejected ({r!r} {code!r}): size/address not allowed by the bootloader")
    print(f"[*] v2: {len(payload)} bytes -> 0x{addr:08X}, crc32 0x{crc:08X}")
    t0 = time.time()
    for off in range(0, len(payload), CHUNK_V2):
        ser.write(payload[off:off + CHUNK_V2])
        expect(ser, b"K", f"ack for chunk @{off}", 2.0)
        progress(min(off + CHUNK_V2, len(payload)), len(payload), t0)
    print()
    expect(ser, b"C", "crc report", 5.0)
    (tcrc,) = struct.unpack("<I", ser.read(4))
    verdict = ser.read(1)
    if verdict != b"O" or tcrc != crc:
        raise IOError(f"CRC mismatch: host 0x{crc:08X}, target 0x{tcrc:08X}")
    print(f"[+] verified (crc32 0x{tcrc:08X}){'; target jumped to the image' if jump else ''}")
    return True


def flash_v1(ser, payload, chunk=256):
    print("[*] v1 (legacy, no acknowledgement): streaming to 0x40000000")
    ser.write(MAGIC_V1)
    time.sleep(0.1)
    ser.write(struct.pack("<I", len(payload)))
    time.sleep(0.1)
    t0 = time.time()
    for off in range(0, len(payload), chunk):
        ser.write(payload[off:off + chunk])
        time.sleep(0.01)
        progress(min(off + chunk, len(payload)), len(payload), t0)
    print("\n[+] sent (v1 cannot verify)")
    return True


def main():
    ap = argparse.ArgumentParser(description="NeuralRV UART loader (protocol v2 + v1 fallback)")
    ap.add_argument("port", nargs="?", help="serial port, e.g. COM3 or /dev/ttyUSB0")
    ap.add_argument("bin_file", help="raw binary (make APP=... produces build/<app>/<app>.bin)")
    ap.add_argument("-b", "--baud", type=int, default=115200)
    ap.add_argument("--addr", type=lambda x: int(x, 0), default=0x40000000, help="load address (v2)")
    ap.add_argument("--no-jump", action="store_true", help="load and verify only")
    ap.add_argument("--protocol", choices=["auto", "1", "2"], default="auto")
    ap.add_argument("--emit", metavar="FILE", help="write the v2 host->target byte stream to FILE and exit")
    ap.add_argument("-v", "--verbose", action="store_true")
    a = ap.parse_args()

    payload = Path(a.bin_file).read_bytes()
    if len(payload) % 4:
        payload += bytes(4 - len(payload) % 4)
    print(f"[*] {a.bin_file}: {len(payload)} bytes")

    if a.emit:
        Path(a.emit).write_bytes(v2_stream(payload, a.addr, not a.no_jump))
        print(f"[*] wrote v2 stream to {a.emit}")
        return 0
    if not a.port:
        ap.error("port is required unless --emit is used")
    try:
        import serial  # pyserial
    except ImportError:
        print("[Error] pyserial missing:  python -m pip install pyserial")
        return 1
    try:
        ser = serial.Serial(a.port, a.baud, timeout=1.0)
    except Exception as exc:  # noqa: BLE001
        print(f"[Error] cannot open {a.port}: {exc}")
        return 1
    try:
        ok = None
        if a.protocol in ("auto", "2"):
            ok = flash_v2(ser, payload, a.addr, not a.no_jump, a.verbose)
            if ok is None and a.protocol == "2":
                print("[Error] no v2 bootloader answered (is the board in the BootROM?)")
                return 1
        if ok is None:
            print("[*] no v2 answer - falling back to protocol v1")
            flash_v1(ser, payload)
        return 0
    except Exception as exc:  # noqa: BLE001
        print(f"\n[Error] {exc}")
        return 1
    finally:
        ser.close()


if __name__ == "__main__":
    sys.exit(main())
