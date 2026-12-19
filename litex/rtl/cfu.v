// =============================================================================
// cfu.v -- NeuralRV tight-coupled INT8 dot-product unit (VexRiscv CFU)
// -----------------------------------------------------------------------------
// Interface: CFU-Playground / LiteX VexRiscv "full+cfu" CfuPlugin bus.
// Instruction: R-type, opcode CUSTOM-0 (0001011),
//   function_id[2:0] = funct3 -> nrv_dot4_core op
//   function_id[9:3] = funct7 (unused, must be 0)
//   inputs_0 = rs1 (4 x int8 activations), inputs_1 = rs2 (4 x int8 weights)
//   outputs_0 -> rd
// The datapath is nrv_dot4_core (shared with the MMIO peripheral nrv_dot4_wb.v).
//
// RSP_REG=1 (default): result registered, 1-cycle latency (safe for Fmax).
// RSP_REG=0          : combinational response (VexRiscv CfuPlugin is built
//                      with allowZeroLatency=true, so this also works).
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module Cfu #(
    parameter RSP_REG = 1
) (
    input  wire        cmd_valid,
    output wire        cmd_ready,
    input  wire [9:0]  cmd_payload_function_id,
    input  wire [31:0] cmd_payload_inputs_0,
    input  wire [31:0] cmd_payload_inputs_1,
    output wire        rsp_valid,
    input  wire        rsp_ready,
    output wire [31:0] rsp_payload_outputs_0,
    input  wire        clk,
    input  wire        reset
);
    wire        fire;
    wire [31:0] result;

    nrv_dot4_core u_core (
        .clk      (clk),
        .rst      (reset),
        .op_valid (fire),
        .op       (cmd_payload_function_id[2:0]),
        .x        (cmd_payload_inputs_0),
        .w        (cmd_payload_inputs_1),
        .v        (cmd_payload_inputs_0),
        .result   (result),
        .acc_q    (),
        .off_q    ()
    );

    generate if (RSP_REG) begin : g_reg
        reg        rv;
        reg [31:0] rd;
        assign cmd_ready = ~rv | rsp_ready;
        assign fire      = cmd_valid & cmd_ready;
        always @(posedge clk) begin
            if (reset) begin
                rv <= 1'b0;
                rd <= 32'd0;
            end else if (cmd_ready) begin
                rv <= cmd_valid;
                if (cmd_valid) rd <= result;
            end
        end
        assign rsp_valid             = rv;
        assign rsp_payload_outputs_0 = rd;
    end else begin : g_comb
        assign cmd_ready             = rsp_ready;
        assign fire                  = cmd_valid & rsp_ready;
        assign rsp_valid             = cmd_valid;
        assign rsp_payload_outputs_0 = result;
    end endgenerate
endmodule

`default_nettype wire
