#!/usr/bin/env python3
"""
Generate rtl/axi4_interconnect.v (1 master -> N slaves AXI4 crossbar/demux).

Single source of truth for the NeuralRV address map lives in SLAVES below and
in docs/MEMORY_MAP.md (keep them in sync; run this script after editing).

Changes vs. the original hand-generated file (Dec 2026, see docs/RTL_FIXES.md):
  * M_AWREADY / M_ARREADY are gated with !wr_active / !rd_active. Before, the
    master could see AWREADY=1 from the slave while the slave's AWVALID was
    gated off, so a second address could be "accepted" and silently dropped.
  * Unmapped addresses get a real DECERR responder (BRESP/RRESP = 2'b11,
    correct number of R beats, WLAST-terminated W sink). Before, BVALID/RVALID
    were stuck at 1 whenever the last route was the error route.
  * Address decode uses fixed bit-field compares instead of a 13-deep chain of
    32-bit magnitude comparators (shallower logic, same map).
  * Slave 13 = DMA configuration port at 0x8000_6000 (was not reachable).
  * Slave 14 = power-management unit at 0x8000_5000 (Dec 2026, rtl/axi4_pmu_slave.v).

Usage: python3 scripts/gen_axi4_interconnect.py [out.v]
"""
import sys

# (index, name, base, size, decode expression in Verilog on 32-bit `a`)
SLAVES = [
    (0,  "On-chip DMEM (BRAM)",          0x00000000, 0x40000000, "a[31:30] == 2'b00"),
    (1,  "GPIO",                         0x80000000, 0x1000,     "a[31:12] == 20'h80000"),
    (2,  "UART",                         0x80001000, 0x1000,     "a[31:12] == 20'h80001"),
    (3,  "Timer (mtime/mtimecmp)",       0x80002000, 0x1000,     "a[31:12] == 20'h80002"),
    (4,  "NPU (ping-pong SRAM + CSRs)",  0x80003000, 0x1000,     "a[31:12] == 20'h80003"),
    (5,  "7-segment display",            0x80004000, 0x1000,     "a[31:12] == 20'h80004"),
    (6,  "USB host (stub-level)",        0x60000000, 0x1000,     "a[31:12] == 20'h60000"),
    (7,  "SDRAM bridge",                 0x40000000, 0x20000000, "a[31:29] == 3'b010"),
    (8,  "L2 cache MESI (STUB)",         0x90000000, 0x10000000, "a[31:28] == 4'h9"),
    (9,  "SD/MMC (STUB)",                0xA0000000, 0x1000,     "a[31:12] == 20'hA0000"),
    (10, "Ethernet MAC (STUB)",          0xB0000000, 0x1000,     "a[31:12] == 20'hB0000"),
    (11, "SPI/QSPI (STUB)",              0xC0000000, 0x1000,     "a[31:12] == 20'hC0000"),
    (12, "MIPI CSI-2 RX (STUB)",         0xD0000000, 0x1000,     "a[31:12] == 20'hD0000"),
    (13, "DMA configuration registers",  0x80006000, 0x1000,     "a[31:12] == 20'h80006"),
    (14, "Power-management unit (PMU)",  0x80005000, 0x1000,     "a[31:12] == 20'h80005"),
]
N = len(SLAVES)
ERR = 15
# Register blocks that take one beat per transaction. A burst to them used to block the bus for ever; it now gets
# DECERR. USB (6) lies in the cached region, so its line fills (read bursts) must still pass.
SINGLE_BEAT_W = [1, 2, 3, 5, 6, 8, 9, 10, 11, 12, 13, 14]
SINGLE_BEAT_R = [i for i in SINGLE_BEAT_W if i != 6]


def ports(i, last):
    s = f"S{i}"
    return f"""    // Slave {i}: {SLAVES[i][1]}
    output wire [ID_WIDTH-1:0] {s}_AWID, output wire [31:0] {s}_AWADDR, output wire [7:0] {s}_AWLEN, output wire [2:0] {s}_AWSIZE, output wire [1:0] {s}_AWBURST, output wire {s}_AWLOCK, output wire [3:0] {s}_AWCACHE, output wire [2:0] {s}_AWPROT, output wire [3:0] {s}_AWQOS, output wire {s}_AWVALID, input wire {s}_AWREADY,
    output wire [31:0] {s}_WDATA, output wire [3:0] {s}_WSTRB, output wire {s}_WLAST, output wire {s}_WVALID, input wire {s}_WREADY,
    input wire [ID_WIDTH-1:0] {s}_BID, input wire [1:0] {s}_BRESP, input wire {s}_BVALID, output wire {s}_BREADY,
    output wire [ID_WIDTH-1:0] {s}_ARID, output wire [31:0] {s}_ARADDR, output wire [7:0] {s}_ARLEN, output wire [2:0] {s}_ARSIZE, output wire [1:0] {s}_ARBURST, output wire {s}_ARLOCK, output wire [3:0] {s}_ARCACHE, output wire [2:0] {s}_ARPROT, output wire [3:0] {s}_ARQOS, output wire {s}_ARVALID, input wire {s}_ARREADY,
    input wire [ID_WIDTH-1:0] {s}_RID, input wire [31:0] {s}_RDATA, input wire [1:0] {s}_RRESP, input wire {s}_RLAST, input wire {s}_RVALID, output wire {s}_RREADY{'' if last else ','}
"""


def mux(name, sel, sig, default, width=None):
    lines = [f"    always @(*) begin", f"        case ({sel})"]
    for i in range(N):
        lines.append(f"            4'd{i}: {name} = S{i}_{sig};")
    lines.append(f"            default: {name} = {default};")
    lines.append("        endcase")
    lines.append("    end")
    return "\n".join(lines) + "\n"


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("-")]
    if len(args) != len(sys.argv) - 1:
        sys.exit(__doc__)
    out = args[0] if args else "rtl/axi4_interconnect.v"
    mm = "\n".join(
        f"//                - Slave {i:<2}: {n:<30} (0x{b:08X} - 0x{b + sz - 1:08X})"
        for (i, n, b, sz, _) in SLAVES)
    v = f"""// =============================================================================
// Module Name:   axi4_interconnect
// Subsystem:     Bus Infrastructure / AXI4 Crossbar Interconnect
// Architecture:  1-Master to {N}-Slave Memory-Mapped AXI4 demultiplexer
// GENERATED by scripts/gen_axi4_interconnect.py -- edit the script, not this file.
// Purpose:       Routes transactions from the central arbiter to {N} slaves.
//                One outstanding write (AW->W->B) and one outstanding read
//                (AR->R...RLAST) at a time; read and write channels are
//                independent. Unmapped addresses receive DECERR (2'b11).
// Memory Map (single source of truth: docs/MEMORY_MAP.md):
{mm}
//                - anything else: DECERR
// Clock/Reset:   clk, rst_n (asynchronous active-low)
// Parameters:    ID_WIDTH: AXI ID width (default 4)
// =============================================================================

`timescale 1ns / 1ps

module axi4_interconnect #(
    parameter ID_WIDTH = 4 // AXI transaction ID bit width
) (
    input wire clk,   // Bus clock
    input wire rst_n, // Asynchronous active-low reset

    // Master port
    input  wire [ID_WIDTH-1:0] M_AWID, input wire [31:0] M_AWADDR, input wire [7:0] M_AWLEN, input wire [2:0] M_AWSIZE, input wire [1:0] M_AWBURST, input wire M_AWLOCK, input wire [3:0] M_AWCACHE, input wire [2:0] M_AWPROT, input wire [3:0] M_AWQOS, input wire M_AWVALID, output wire M_AWREADY,
    input  wire [31:0] M_WDATA, input wire [3:0] M_WSTRB, input wire M_WLAST, input wire M_WVALID, output wire M_WREADY,
    output wire [ID_WIDTH-1:0] M_BID, output wire [1:0] M_BRESP, output wire M_BVALID, input wire M_BREADY,
    input  wire [ID_WIDTH-1:0] M_ARID, input wire [31:0] M_ARADDR, input wire [7:0] M_ARLEN, input wire [2:0] M_ARSIZE, input wire [1:0] M_ARBURST, input wire M_ARLOCK, input wire [3:0] M_ARCACHE, input wire [2:0] M_ARPROT, input wire [3:0] M_ARQOS, input wire M_ARVALID, output wire M_ARREADY,
    output wire [ID_WIDTH-1:0] M_RID, output wire [31:0] M_RDATA, output wire [1:0] M_RRESP, output wire M_RLAST, output wire M_RVALID, input wire M_RREADY,

"""
    v += "".join(ports(i, i == N - 1) for i in range(N))
    v += ");\n\n"
    dec = "\n".join(
        f"            {'if' if k == 0 else 'else if'} ({expr}) decode_addr = 4'd{i};"
        for k, (i, _, _, _, expr) in enumerate(SLAVES))
    v += f"""    // -------------------------------------------------------------------------
    // Address decode (bit-field compares; regions are disjoint so order is free)
    // -------------------------------------------------------------------------
    function [3:0] decode_addr(input [31:0] a);
        begin
{dec}
            else decode_addr = 4'd{ERR};
        end
    endfunction

    // Slaves with a register port accept single beats only: a burst to them goes to the DECERR responder
    // (25 Dec 2026; it used to block the bus for ever). Test: sim/soc_directed (dma_config).
    localparam [15:0] SINGLE_BEAT_W = 16'h{sum(1 << i for i in SINGLE_BEAT_W):04X};
    localparam [15:0] SINGLE_BEAT_R = 16'h{sum(1 << i for i in SINGLE_BEAT_R):04X};
    wire [3:0] aw_dec    = decode_addr(M_AWADDR);
    wire [3:0] ar_dec    = decode_addr(M_ARADDR);
    wire [3:0] aw_target = (M_AWLEN != 8'd0 && SINGLE_BEAT_W[aw_dec]) ? 4'd{ERR} : aw_dec;
    wire [3:0] ar_target = (M_ARLEN != 8'd0 && SINGLE_BEAT_R[ar_dec]) ? 4'd{ERR} : ar_dec;

    // -------------------------------------------------------------------------
    // Write route tracking (AW -> W -> B)
    // -------------------------------------------------------------------------
    reg       wr_active;     // a write transaction is in flight (until B handshake)
    reg       w_open;        // W beats still expected (until WLAST)
    reg [3:0] wr_sel;        // latched target of the in-flight write
    wire      aw_hs = M_AWVALID && M_AWREADY;
    wire      w_hs  = M_WVALID && M_WREADY;
    wire      b_hs  = M_BVALID && M_BREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_active <= 1'b0;
            w_open    <= 1'b0;
            wr_sel    <= 4'd{ERR};
        end else begin
            if (aw_hs) begin
                wr_active <= 1'b1;
                w_open    <= 1'b1;
                wr_sel    <= aw_target;
            end
            if (w_hs && M_WLAST) w_open <= 1'b0;
            if (b_hs) wr_active <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // Read route tracking (AR -> R ... RLAST)
    // -------------------------------------------------------------------------
    reg       rd_active;
    reg [3:0] rd_sel;
    wire      ar_hs = M_ARVALID && M_ARREADY;
    wire      r_hs  = M_RVALID && M_RREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_active <= 1'b0;
            rd_sel    <= 4'd{ERR};
        end else begin
            if (ar_hs) begin
                rd_active <= 1'b1;
                rd_sel    <= ar_target;
            end
            if (r_hs && M_RLAST) rd_active <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // DECERR responder for unmapped addresses
    // -------------------------------------------------------------------------
    reg                err_bvalid;
    reg [ID_WIDTH-1:0] err_bid;
    reg                err_rvalid;
    reg [ID_WIDTH-1:0] err_rid;
    reg [7:0]          err_rbeats;   // beats remaining after the current one

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            err_bvalid <= 1'b0; err_bid <= {{ID_WIDTH{{1'b0}}}};
            err_rvalid <= 1'b0; err_rid <= {{ID_WIDTH{{1'b0}}}}; err_rbeats <= 8'd0;
        end else begin
            if (aw_hs && aw_target == 4'd{ERR}) err_bid <= M_AWID;
            if (w_hs && M_WLAST && wr_sel == 4'd{ERR}) err_bvalid <= 1'b1;
            if (b_hs && wr_sel == 4'd{ERR}) err_bvalid <= 1'b0;
            if (ar_hs && ar_target == 4'd{ERR}) begin
                err_rvalid <= 1'b1; err_rid <= M_ARID; err_rbeats <= M_ARLEN;
            end else if (r_hs && rd_sel == 4'd{ERR}) begin
                if (err_rbeats == 8'd0) err_rvalid <= 1'b0;
                else err_rbeats <= err_rbeats - 8'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Master -> slave fan-out (payload broadcast, VALID/READY steered)
    // -------------------------------------------------------------------------
"""
    for i in range(N):
        s = f"S{i}"
        v += f"""    assign {s}_AWVALID = M_AWVALID && !wr_active && (aw_target == 4'd{i});
    assign {s}_AWID = M_AWID; assign {s}_AWADDR = M_AWADDR; assign {s}_AWLEN = M_AWLEN; assign {s}_AWSIZE = M_AWSIZE; assign {s}_AWBURST = M_AWBURST; assign {s}_AWLOCK = M_AWLOCK; assign {s}_AWCACHE = M_AWCACHE; assign {s}_AWPROT = M_AWPROT; assign {s}_AWQOS = M_AWQOS;
    assign {s}_WVALID  = M_WVALID && w_open && (wr_sel == 4'd{i});
    assign {s}_WDATA = M_WDATA; assign {s}_WSTRB = M_WSTRB; assign {s}_WLAST = M_WLAST;
    assign {s}_BREADY  = M_BREADY && wr_active && (wr_sel == 4'd{i});
    assign {s}_ARVALID = M_ARVALID && !rd_active && (ar_target == 4'd{i});
    assign {s}_ARID = M_ARID; assign {s}_ARADDR = M_ARADDR; assign {s}_ARLEN = M_ARLEN; assign {s}_ARSIZE = M_ARSIZE; assign {s}_ARBURST = M_ARBURST; assign {s}_ARLOCK = M_ARLOCK; assign {s}_ARCACHE = M_ARCACHE; assign {s}_ARPROT = M_ARPROT; assign {s}_ARQOS = M_ARQOS;
    assign {s}_RREADY  = M_RREADY && rd_active && (rd_sel == 4'd{i});

"""
    v += """    // -------------------------------------------------------------------------
    // Slave -> master return muxes
    // -------------------------------------------------------------------------
    reg aw_ready_sel, w_ready_sel, b_valid_sel, ar_ready_sel, r_valid_sel, r_last_sel;
    reg [ID_WIDTH-1:0] b_id_sel, r_id_sel;
    reg [1:0] b_resp_sel, r_resp_sel;
    reg [31:0] r_data_sel;

"""
    v += mux("aw_ready_sel", "aw_target", "AWREADY", "1'b1")
    v += mux("w_ready_sel", "wr_sel", "WREADY", "1'b1")
    v += mux("b_valid_sel", "wr_sel", "BVALID", "err_bvalid")
    v += mux("b_id_sel", "wr_sel", "BID", "err_bid")
    v += mux("b_resp_sel", "wr_sel", "BRESP", "2'b11")
    v += mux("ar_ready_sel", "ar_target", "ARREADY", "1'b1")
    v += mux("r_valid_sel", "rd_sel", "RVALID", "err_rvalid")
    v += mux("r_id_sel", "rd_sel", "RID", "err_rid")
    v += mux("r_data_sel", "rd_sel", "RDATA", "32'h0000_0000")
    v += mux("r_resp_sel", "rd_sel", "RRESP", "2'b11")
    v += mux("r_last_sel", "rd_sel", "RLAST", "(err_rbeats == 8'd0)")
    v += """
    assign M_AWREADY = !wr_active && aw_ready_sel;
    assign M_WREADY  = w_open && w_ready_sel;
    assign M_BVALID  = wr_active && b_valid_sel;
    assign M_BID     = b_id_sel;
    assign M_BRESP   = b_resp_sel;
    assign M_ARREADY = !rd_active && ar_ready_sel;
    assign M_RVALID  = rd_active && r_valid_sel;
    assign M_RID     = r_id_sel;
    assign M_RDATA   = r_data_sel;
    assign M_RRESP   = r_resp_sel;
    assign M_RLAST   = r_last_sel;

endmodule
"""
    with open(out, "w", newline="\n") as f:      # LF on Windows too: check_generated.py compares bytes
        f.write(v)
    print(f"wrote {out} ({N} slaves)")


if __name__ == "__main__":
    main()
