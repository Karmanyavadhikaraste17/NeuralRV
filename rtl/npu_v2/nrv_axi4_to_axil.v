// =============================================================================
// Module Name:   nrv_axi4_to_axil
// Subsystem:     NeuralRV NPU v2 - SoC integration
// Purpose:       Minimal AXI4 (full) slave -> AXI4-Lite master bridge so that
//                the AXI-Lite accelerator can sit on a slave port of the
//                existing NeuralRV AXI4 crossbar (rtl/axi4_interconnect.v).
//                * Bursts are split into single 32-bit AXI-Lite beats.
//                * INCR and WRAP bursts increment the address by 4 per beat
//                  (WRAP is treated as INCR - not used by the NeuralRV
//                  masters); FIXED keeps the address.
//                * Only 32-bit beats are supported (AxSIZE is ignored);
//                  narrow writes still work through WSTRB.
//                * One write and one read transaction in flight (independent
//                  channels); IDs are echoed on B / R.
//                * BRESP/RRESP propagate the AXI-Lite responses (OR-ed over a
//                  write burst).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module nrv_axi4_to_axil #(
    parameter integer ID_WIDTH = 4
) (
    input  wire                 clk,
    input  wire                 rst_n,
    // AXI4 slave
    input  wire [ID_WIDTH-1:0]  S_AWID,
    input  wire [31:0]          S_AWADDR,
    input  wire [7:0]           S_AWLEN,
    input  wire [1:0]           S_AWBURST,
    input  wire                 S_AWVALID,
    output wire                 S_AWREADY,
    input  wire [31:0]          S_WDATA,
    input  wire [3:0]           S_WSTRB,
    input  wire                 S_WVALID,
    output wire                 S_WREADY,
    output reg  [ID_WIDTH-1:0]  S_BID,
    output reg  [1:0]           S_BRESP,
    output reg                  S_BVALID,
    input  wire                 S_BREADY,
    input  wire [ID_WIDTH-1:0]  S_ARID,
    input  wire [31:0]          S_ARADDR,
    input  wire [7:0]           S_ARLEN,
    input  wire [1:0]           S_ARBURST,
    input  wire                 S_ARVALID,
    output wire                 S_ARREADY,
    output reg  [ID_WIDTH-1:0]  S_RID,
    output reg  [31:0]          S_RDATA,
    output reg  [1:0]           S_RRESP,
    output reg                  S_RLAST,
    output reg                  S_RVALID,
    input  wire                 S_RREADY,
    // AXI4-Lite master
    output reg  [31:0]          m_awaddr,
    output reg                  m_awvalid,
    input  wire                 m_awready,
    output reg  [31:0]          m_wdata,
    output reg  [3:0]           m_wstrb,
    output reg                  m_wvalid,
    input  wire                 m_wready,
    input  wire [1:0]           m_bresp,
    input  wire                 m_bvalid,
    output wire                 m_bready,
    output reg  [31:0]          m_araddr,
    output reg                  m_arvalid,
    input  wire                 m_arready,
    input  wire [31:0]          m_rdata,
    input  wire [1:0]           m_rresp,
    input  wire                 m_rvalid,
    output wire                 m_rready
);
    // ---------------------------------------------------------------- write
    localparam [2:0] W_IDLE = 3'd0, W_DATA = 3'd1, W_LITE = 3'd2, W_RESP = 3'd3, W_B = 3'd4;
    reg [2:0] ws;
    reg [7:0] wlen, wcnt;
    reg [1:0] wburst;

    assign S_AWREADY = (ws == W_IDLE);
    assign S_WREADY  = (ws == W_DATA);
    assign m_bready  = (ws == W_RESP);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ws <= W_IDLE; wlen <= 8'd0; wcnt <= 8'd0; wburst <= 2'd0;
            S_BID <= {ID_WIDTH{1'b0}}; S_BRESP <= 2'b00; S_BVALID <= 1'b0;
            m_awaddr <= 32'd0; m_awvalid <= 1'b0; m_wdata <= 32'd0; m_wstrb <= 4'd0; m_wvalid <= 1'b0;
        end else begin
            case (ws)
                W_IDLE: if (S_AWVALID) begin
                    S_BID    <= S_AWID;
                    m_awaddr <= S_AWADDR;
                    wlen     <= S_AWLEN;
                    wburst   <= S_AWBURST;
                    wcnt     <= 8'd0;
                    S_BRESP  <= 2'b00;
                    ws       <= W_DATA;
                end
                W_DATA: if (S_WVALID) begin
                    m_wdata   <= S_WDATA;
                    m_wstrb   <= S_WSTRB;
                    m_awvalid <= 1'b1;
                    m_wvalid  <= 1'b1;
                    ws        <= W_LITE;
                end
                W_LITE: begin
                    if (m_awvalid && m_awready) m_awvalid <= 1'b0;
                    if (m_wvalid && m_wready)   m_wvalid  <= 1'b0;
                    if ((!m_awvalid || m_awready) && (!m_wvalid || m_wready)) ws <= W_RESP;
                end
                W_RESP: if (m_bvalid) begin
                    S_BRESP <= S_BRESP | m_bresp;
                    if (wcnt == wlen) begin
                        S_BVALID <= 1'b1;
                        ws       <= W_B;
                    end else begin
                        wcnt <= wcnt + 8'd1;
                        if (wburst != 2'b00) m_awaddr <= m_awaddr + 32'd4;
                        ws <= W_DATA;
                    end
                end
                W_B: if (S_BREADY) begin
                    S_BVALID <= 1'b0;
                    ws       <= W_IDLE;
                end
                default: ws <= W_IDLE;
            endcase
        end
    end

    // ---------------------------------------------------------------- read
    localparam [1:0] R_IDLE = 2'd0, R_LITE = 2'd1, R_WAIT = 2'd2, R_BEAT = 2'd3;
    reg [1:0] rs;
    reg [7:0] rlen, rcnt;
    reg [1:0] rburst;

    assign S_ARREADY = (rs == R_IDLE);
    assign m_rready  = (rs == R_WAIT);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rs <= R_IDLE; rlen <= 8'd0; rcnt <= 8'd0; rburst <= 2'd0;
            S_RID <= {ID_WIDTH{1'b0}}; S_RDATA <= 32'd0; S_RRESP <= 2'b00; S_RLAST <= 1'b0; S_RVALID <= 1'b0;
            m_araddr <= 32'd0; m_arvalid <= 1'b0;
        end else begin
            case (rs)
                R_IDLE: if (S_ARVALID) begin
                    S_RID     <= S_ARID;
                    m_araddr  <= S_ARADDR;
                    rlen      <= S_ARLEN;
                    rburst    <= S_ARBURST;
                    rcnt      <= 8'd0;
                    m_arvalid <= 1'b1;
                    rs        <= R_LITE;
                end
                R_LITE: if (m_arready) begin
                    m_arvalid <= 1'b0;
                    rs        <= R_WAIT;
                end
                R_WAIT: if (m_rvalid) begin
                    S_RDATA  <= m_rdata;
                    S_RRESP  <= m_rresp;
                    S_RLAST  <= (rcnt == rlen);
                    S_RVALID <= 1'b1;
                    rs       <= R_BEAT;
                end
                R_BEAT: if (S_RREADY) begin
                    S_RVALID <= 1'b0;
                    S_RLAST  <= 1'b0;
                    if (rcnt == rlen) rs <= R_IDLE;
                    else begin
                        rcnt <= rcnt + 8'd1;
                        if (rburst != 2'b00) m_araddr <= m_araddr + 32'd4;
                        m_arvalid <= 1'b1;
                        rs <= R_LITE;
                    end
                end
                default: rs <= R_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
