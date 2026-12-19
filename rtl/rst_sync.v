// =============================================================================
// Module Name: rst_sync
// Subsystem:   Reset Infrastructure / Clock & Reset Management
//
// Architectural Purpose:
//   Provides robust reset synchronization with asynchronous assertion and
//   synchronous deassertion. In FPGA and ASIC architectures, an unsynchronized
//   reset release can cause setup or hold timing violations (recovery/removal
//   time violations) on register clock inputs, inducing metastability.
//   This module utilizes a configurable multi-stage shift register (synchronizer
//   chain) that instantly asserts reset upon an active-low event and cleanly
//   releases reset synchronously with the target clock domain after STAGES clock
//   cycles, guaranteeing deterministic system power-on and recovery.
//
// Clock & Reset Domains:
//   clk:        Target synchronous clock domain.
//   rst_n_in:   Raw asynchronous active-low input reset (e.g., pushbutton or PLL lock).
//   rst_n_out:  Synchronized active-low output reset aligned to clk.
//
// Parameters:
//   STAGES: Number of synchronization flip-flop stages (default: 3).
//           Higher stage counts reduce Mean Time Between Failures (MTBF)
//           due to metastability.
// =============================================================================

module rst_sync #(
    parameter STAGES = 3
) (
    input  wire clk,
    input  wire rst_n_in,
    output wire rst_n_out
);

    // -------------------------------------------------------------------------
    // Synchronizer Flip-Flop Chain
    // -------------------------------------------------------------------------
    // On rst_n_in assertion (low), all flip-flops in the synchronizer chain
    // are asynchronously cleared to 0 without waiting for a clock edge.
    // When rst_n_in is deasserted (high), logic 1 is shifted through the chain
    // on each rising edge of clk, asserting rst_n_out high after STAGES cycles.
    // -------------------------------------------------------------------------
    reg [STAGES-1:0] sync_chain;

    always @(posedge clk or negedge rst_n_in) begin
        if (!rst_n_in) begin
            sync_chain <= {STAGES{1'b0}};
        end else begin
            sync_chain <= {sync_chain[STAGES-2:0], 1'b1};
        end
    end

    // Output is taken from the final stage of the synchronization chain
    assign rst_n_out = sync_chain[STAGES-1];

endmodule
