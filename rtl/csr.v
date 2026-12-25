// =============================================================================
// Module Name:   csr
// Subsystem:     CPU Core Pipeline / Privileged Architecture & Interrupt Control
// Architecture:  RISC-V Privileged Architecture (Machine Mode Minimal Subset)
// Purpose:       Maintains architectural Control and Status Registers (CSRs)
//                for Machine Mode (M-Mode). Handles synchronous trap entry
//                (e.g., ECALL), asynchronous interrupt servicing (timer and
//                external peripherals), trap return (MRET), and CSR atomic
//                read/write/set/clear instructions (CSRRW, CSRRS, CSRRC).
// Clock/Reset:   - clk:   System clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - CSR instruction interface: csr_addr, csr_we, csr_op, csr_wdata, csr_rdata
//                - Execution stage commit state: commit_pc, is_exception, ex_cause, mret_exec
//                - Hardware interrupts: ext_irq, tmr_irq
//                - CPU fetch redirection: trap_take, mret_take, trap_target
// Parameters:    - HART_ID: value returned by the mhartid CSR (0xF14)
// Read-only counters (added Dec 2026 so firmware can measure cycles):
//                0xB00/0xC00 mcycle/cycle, 0xB80/0xC80 mcycleh/cycleh,
//                0xB02/0xC02 minstret/instret, 0xB82/0xC82 minstreth/instreth,
//                0xC01/0xC81 time/timeh (aliased to cycle), 0xF14 mhartid,
//                0x301 misa (RV32IM). Writes to these addresses are ignored.
// =============================================================================

`timescale 1ns/1ps

module csr #(
    parameter [31:0] HART_ID = 32'd0  // mhartid value
) (
    input  wire        clk,          // System clock
    input  wire        rst_n,        // Asynchronous active-low reset

    // -------------------------------------------------------------------------
    // Execution Stage Instruction Interface
    // -------------------------------------------------------------------------
    input  wire [11:0] csr_addr,     // 12-bit CSR architectural address
    input  wire        csr_we,       // CSR write enable
    input  wire [1:0]  csr_op,       // Operation: 01=CSRRW (write), 10=CSRRS (set), 11=CSRRC (clear)
    input  wire [31:0] csr_wdata,    // Write data from register rs1 or zero-extended immediate
    output reg  [31:0] csr_rdata,    // Read data returned to destination register rd

    // -------------------------------------------------------------------------
    // CPU Execution State & Trap Coordination
    // -------------------------------------------------------------------------
    input  wire [31:0] commit_pc,    // Program counter of the trapping/committing instruction
    input  wire        is_exception, // Synchronous exception flag (e.g., ECALL)
    input  wire [3:0]  ex_cause,     // Exception cause code if is_exception asserted
    input  wire        mret_exec,    // MRET instruction executed in EX stage

    // -------------------------------------------------------------------------
    // Hardware Interrupt Lines
    // -------------------------------------------------------------------------
    input  wire        ext_irq,      // External interrupt line (UART, NPU, Peripherals) -> MEIP
    input  wire        tmr_irq,      // Timer interrupt line (Timer peripheral) -> MTIP
    input  wire        irq_window,   // 1 = an interrupt may be taken this cycle (EX holds a
                                     //     valid, non-stalled instruction -> precise mepc)

    // Performance counters (read-only CSR view)
    input  wire [63:0] cycle_count,  // free-running cycle counter from the core
    input  wire [63:0] instr_count,  // retired-instruction counter from the core

    // -------------------------------------------------------------------------
    // Trap Redirection Outputs to Instruction Fetch (IF) Stage
    // -------------------------------------------------------------------------
    output wire        trap_take,    // Forces pipeline flush and redirection to mtvec
    output wire        mret_take,    // Forces pipeline flush and redirection to mepc
    output wire [31:0] trap_target,  // Redirection target address (mtvec or mepc)
    output wire        wake_pending  // |(mip & mie): WFI wake-up condition (ignores mstatus.MIE, Dec 2026)
);

    // -------------------------------------------------------------------------
    // Architectural CSR Register Storage
    // -------------------------------------------------------------------------
    reg [31:0] mstatus;   // Machine Status (tracks global interrupt enable state)
    reg [31:0] mie;       // Machine Interrupt Enable mask register
    reg [31:0] mtvec;     // Machine Trap Vector Base Address register
    reg [31:0] mscratch;  // Machine Scratch register for context switching
    reg [31:0] mepc;      // Machine Exception Program Counter
    reg [31:0] mcause;    // Machine Cause register (records trap / interrupt origin)
    wire [31:0] mip;      // Machine Interrupt Pending register (hardware status)

    // Hardware interrupt pending register (mip) mapping:
    //   - Bit 11: MEIP (Machine External Interrupt Pending)
    //   - Bit 7:  MTIP (Machine Timer Interrupt Pending)
    assign mip = {20'd0, ext_irq, 3'd0, tmr_irq, 7'd0};

    // Extract mstatus interrupt status fields:
    //   - Bit 3: MIE  (Machine Interrupt Enable)
    //   - Bit 7: MPIE (Machine Previous Interrupt Enable)
    wire mstatus_mie  = mstatus[3];
    wire mstatus_mpie = mstatus[7];

    // Interrupt evaluation logic: active when pending bit is set and enabled in mie
    wire meip = mip[11] & mie[11];
    wire mtip = mip[7]  & mie[7];
    // FIX (Dec 2026, was sdk/sim/rtl_patches/03): interrupts are only accepted in a
    // cycle where EX holds a valid, non-stalled instruction. That instruction is
    // squashed and its PC (commit_pc) saved in mepc, so it is re-executed exactly
    // once after mret. Before the fix an interrupt could be taken while EX held a
    // bubble (stale PC -> an instruction was replayed) or a stalled load/store/
    // mul-div (it completed AND was replayed after mret). mip still shows the raw lines.
    wire any_interrupt = mstatus_mie & (meip | mtip) & irq_window;
    // WFI (Dec 2026): the hart wakes when an enabled interrupt is pending, even
    // with mstatus.MIE = 0 (privileged spec 3.3.3); the trap itself still needs MIE.
    assign wake_pending = meip | mtip;

    // Trap assertion and target address formulation
    assign trap_take   = any_interrupt | is_exception;
    assign mret_take   = mret_exec;
    // FIX (25 Dec 2026): mepc was preferred when an interrupt was taken on MRET itself (possible only with
    // MIE = 1 at MRET). The state changed as for a trap but execution went to mepc: the interrupt was lost
    // and MIE stayed 0. Test: sim/soc_directed (irq_on_mret).
    assign trap_target = trap_take ? {mtvec[31:2], 2'b00} : mepc; // direct mode

    // -------------------------------------------------------------------------
    // CSR Atomic Update Value Computation
    // -------------------------------------------------------------------------
    wire [31:0] next_csr_data;
    assign next_csr_data = (csr_op == 2'b01) ? csr_wdata :              // CSRRW: atomic write
                           (csr_op == 2'b10) ? (csr_rdata | csr_wdata)  : // CSRRS: atomic bit set
                           (csr_op == 2'b11) ? (csr_rdata & ~csr_wdata) : // CSRRC: atomic bit clear
                           csr_wdata;

    // -------------------------------------------------------------------------
    // Synchronous State Machine & Register Update Process
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus  <= 32'd0;
            mie      <= 32'd0;
            mtvec    <= 32'd0;
            mscratch <= 32'd0;
            mepc     <= 32'd0;
            mcause   <= 32'd0;
        end else begin
            // Priority 1: Trap Entry (Interrupt or Synchronous Exception)
            if (trap_take) begin
                mepc        <= commit_pc;         // Save program counter of offending instruction
                mstatus[7]  <= mstatus[3];        // MPIE <= MIE (save prior interrupt status)
                mstatus[3]  <= 1'b0;              // MIE  <= 0   (disable interrupts globally)
                if (any_interrupt) begin
                    // Highest priority: External interrupt (0x8000000B), then Timer (0x80000007)
                    mcause  <= meip ? 32'h8000_000B : 32'h8000_0007;
                end else begin
                    mcause  <= {28'd0, ex_cause}; // Synchronous exception code (e.g., ECALL = 11)
                end
            end
            // Priority 2: Trap Return (MRET instruction)
            else if (mret_exec) begin
                mstatus[3]  <= mstatus[7];        // MIE  <= MPIE (restore prior interrupt state)
                mstatus[7]  <= 1'b1;              // MPIE <= 1
            end
            // Priority 3: Architectural CSR Write Operation
            else if (csr_we) begin
                case (csr_addr)
                    12'h300: mstatus  <= {next_csr_data[31:8], next_csr_data[7], 3'b000, next_csr_data[3], 3'b000};
                    12'h304: mie      <= {next_csr_data[31:12], next_csr_data[11], 3'b000, next_csr_data[7], 7'b0000000};
                    12'h305: mtvec    <= next_csr_data;
                    12'h340: mscratch <= next_csr_data;
                    12'h341: mepc     <= next_csr_data;
                    12'h342: mcause   <= next_csr_data;
                    default: ; // read-only / unimplemented CSRs ignore writes
                endcase
            end
        end
    end

    // -------------------------------------------------------------------------
    // Combinational CSR Read Multiplexer
    // -------------------------------------------------------------------------
    always @(*) begin
        case (csr_addr)
            12'h300: csr_rdata = mstatus;
            12'h304: csr_rdata = mie;
            12'h305: csr_rdata = mtvec;
            12'h340: csr_rdata = mscratch;
            12'h341: csr_rdata = mepc;
            12'h342: csr_rdata = mcause;
            12'h344: csr_rdata = mip; // Read-only hardware status
            12'h301: csr_rdata = 32'h4000_1100;      // misa: MXL=1 (RV32), I + M
            12'hF14: csr_rdata = HART_ID;            // mhartid
            12'hB00, 12'hC00, 12'hC01: csr_rdata = cycle_count[31:0];
            12'hB80, 12'hC80, 12'hC81: csr_rdata = cycle_count[63:32];
            12'hB02, 12'hC02: csr_rdata = instr_count[31:0];
            12'hB82, 12'hC82: csr_rdata = instr_count[63:32];
            default: csr_rdata = 32'd0;
        endcase
    end

endmodule
