import sys
import struct

def elf_bin_to_hex(bin_file, hex_file):
    with open(bin_file, 'rb') as f:
        data = f.read()

    # Pad data to multiple of 4 bytes
    if len(data) % 4 != 0:
        data += b'\x00' * (4 - (len(data) % 4))

    words = struct.unpack(f'<{len(data)//4}I', data)
    
    with open(hex_file, 'w') as f:
        for w in words:
            f.write(f'{w:08x}\n')

if __name__ == '__main__':
    if len(sys.argv) != 3:
        print("Usage: python elf2hex.py <input.bin> <output.hex>")
        sys.exit(1)
    elf_bin_to_hex(sys.argv[1], sys.argv[2])
    print(f"Generated {sys.argv[2]}")
