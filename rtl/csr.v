// -----------------------------------------------------------------------
// csr.v - Control and Status Registers for RV32I M-Mode
// Supports minimal subset for timer/external interrupts.
// -----------------------------------------------------------------------
module csr (
    input  wire        clk,
    input  wire        rst_n,

    // Instruction interface (EX stage)
    input  wire [11:0] csr_addr,
    input  wire        csr_we,
    input  wire [1:0]  csr_op,      // 01=CSRRW, 10=CSRRS, 11=CSRRC
    input  wire [31:0] csr_wdata,
    output reg  [31:0] csr_rdata,

    // CPU execution state
    input  wire [31:0] commit_pc,   // PC of the instruction currently in EX
    input  wire        is_exception, // Synchronous exception (e.g. ECALL)
    input  wire [3:0]  ex_cause,     // Cause if is_exception=1
    input  wire        mret_exec,   // MRET instruction executed

    // Hardware Interrupts
    input  wire        ext_irq,     // External (UART, NPU) -> MEIP
    input  wire        tmr_irq,     // Timer -> MTIP

    // Trap outputs to CPU fetch stage
    output wire        trap_take,   // Force jump to mtvec
    output wire        mret_take,   // Force jump to mepc
    output wire [31:0] trap_target  // Next PC (either mtvec or mepc)
);

    // CSR State
    reg [31:0] mstatus;   // Global interrupt enable
    reg [31:0] mie;       // Interrupt enable mask
    reg [31:0] mtvec;     // Trap vector base address
    reg [31:0] mscratch;  // Scratch register
    reg [31:0] mepc;      // Exception PC
    reg [31:0] mcause;    // Trap cause
    wire [31:0] mip;      // Interrupt pending

    // mip is read-only from CSR perspective (driven by hardware lines)
    assign mip = {20'd0, ext_irq, 3'd0, tmr_irq, 7'd0};

    // MSTATUS bit mappings
    wire mstatus_mie  = mstatus[3];
    wire mstatus_mpie = mstatus[7];

    // Interrupt evaluation
    wire meip = mip[11] & mie[11];
    wire mtip = mip[7]  & mie[7];
    wire any_interrupt = mstatus_mie & (meip | mtip);
    
    // We only take a trap if there's an interrupt, or an exception (ECALL)
    assign trap_take = any_interrupt | is_exception;
    assign mret_take = mret_exec;
    assign trap_target = mret_exec ? mepc : {mtvec[31:2], 2'b00}; // Direct mode only for simplicity

    // Write logic
    wire [31:0] next_csr_data;
    assign next_csr_data = (csr_op == 2'b01) ? csr_wdata :              // CSRRW
                           (csr_op == 2'b10) ? (csr_rdata | csr_wdata) : // CSRRS
                           (csr_op == 2'b11) ? (csr_rdata & ~csr_wdata) : // CSRRC
                           csr_wdata;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mstatus  <= 32'd0;
            mie      <= 32'd0;
            mtvec    <= 32'd0;
            mscratch <= 32'd0;
            mepc     <= 32'd0;
            mcause   <= 32'd0;
        end else begin
            // 1. Trap entry
            if (trap_take) begin
                mepc <= commit_pc; // Save PC
                mstatus[7] <= mstatus[3]; // MPIE = MIE
                mstatus[3] <= 1'b0;       // MIE = 0
                if (any_interrupt) begin
                    mcause <= meip ? 32'h8000_000B : // Machine external interrupt
                                     32'h8000_0007;  // Machine timer interrupt
                end else begin
                    mcause <= {28'd0, ex_cause};
                end
            end
            // 2. Trap return
            else if (mret_exec) begin
                mstatus[3] <= mstatus[7]; // MIE = MPIE
                mstatus[7] <= 1'b1;       // MPIE = 1
            end
            // 3. Normal CSR write
            else if (csr_we) begin
                case (csr_addr)
                    12'h300: mstatus  <= {next_csr_data[31:8], next_csr_data[7], 3'b000, next_csr_data[3], 3'b000};
                    12'h304: mie      <= {next_csr_data[31:12], next_csr_data[11], 3'b000, next_csr_data[7], 7'b0000000};
                    12'h305: mtvec    <= next_csr_data;
                    12'h340: mscratch <= next_csr_data;
                    12'h341: mepc     <= next_csr_data;
                    12'h342: mcause   <= next_csr_data;
                endcase
            end
        end
    end

    // Read logic
    always @(*) begin
        case (csr_addr)
            12'h300: csr_rdata = mstatus;
            12'h304: csr_rdata = mie;
            12'h305: csr_rdata = mtvec;
            12'h340: csr_rdata = mscratch;
            12'h341: csr_rdata = mepc;
            12'h342: csr_rdata = mcause;
            12'h344: csr_rdata = mip;
            default: csr_rdata = 32'd0;
        endcase
    end

endmodule
