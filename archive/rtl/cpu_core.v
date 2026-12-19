// -----------------------------------------------------------------------
// cpu_core.v - RV32I datapath, driven by a GENUINE handshake-based
// AXI4-Lite bus (via axi4lite_master_bridge). This CPU makes NO
// assumption about how many cycles a memory access takes - it simply
// waits for imem_valid (fetch complete) and dmem_done (load/store
// complete) before advancing. This means it is correct regardless of
// slave latency: 1-cycle Block RAM today, or a slower/stalling
// AXI4-Lite peripheral added later - no shortcuts, no fixed-latency
// assumptions baked into the CPU.
//
//     S_FETCH    : hold pc on imem_addr, wait for imem_valid
//     S_EXEC     : instr is valid. Decode + ALU + branch/jump target.
//                  If the instruction touches memory (load or store),
//                  issue the request (dmem_we/dmem_re pulse once here)
//                  and move to S_MEM_WAIT. Otherwise write back
//                  immediately and return to S_FETCH.
//     S_MEM_WAIT : wait for dmem_done (asserted by the bridge once the
//                  AXI4-Lite write-response or read-data handshake has
//                  actually completed). On done, write back (for
//                  loads) and return to S_FETCH.
// -----------------------------------------------------------------------
module cpu_core (
    input  wire        clk,
    input  wire        rst_n,

    // instruction bus (handshake-qualified: rdata only valid on the
    // cycle imem_valid pulses)
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    input  wire        imem_valid,

    // data bus (handshake-qualified: rdata only valid on the cycle
    // dmem_done pulses for a load; dmem_done also signals write-
    // complete for a store)
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire         dmem_we,
    output wire         dmem_re,
    input  wire [31:0] dmem_rdata,
    input  wire         dmem_done
);
    // ------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------
    localparam S_FETCH    = 2'd0,
               S_EXEC     = 2'd1,
               S_MEM_WAIT = 2'd2;

    reg [1:0] state, state_next;

    // ------------------------------------------------------------
    // Program counter (advances only once an instruction fully
    // completes - i.e. after its bus transaction, if any, is done)
    // ------------------------------------------------------------
    reg  [31:0] pc;
    wire [31:0] pc_next;
    wire [31:0] pc_plus4 = pc + 32'd4;

    assign imem_addr = pc;
    wire [31:0] instr = imem_rdata;

    // ------------------------------------------------------------
    // Instruction fields
    // ------------------------------------------------------------
    wire [6:0] opcode = instr[6:0];
    wire [4:0] rd_a   = instr[11:7];
    wire [2:0] funct3 = instr[14:12];
    wire [4:0] rs1_a  = instr[19:15];
    wire [4:0] rs2_a  = instr[24:20];
    wire [6:0] funct7 = instr[31:25];

    // ------------------------------------------------------------
    // Control
    // ------------------------------------------------------------
    wire        reg_write, mem_write, branch, jump, jump_reg, alu_src_b;
    wire [1:0]  result_src, alu_src_a;
    wire [3:0]  alu_ctrl;

    control_unit u_ctrl (
        .opcode(opcode), .funct3(funct3), .funct7(funct7),
        .reg_write(reg_write), .mem_write(mem_write),
        .result_src(result_src), .alu_src_a(alu_src_a), .alu_src_b(alu_src_b),
        .branch(branch), .jump(jump), .jump_reg(jump_reg),
        .alu_ctrl(alu_ctrl)
    );

    wire is_load     = (result_src == 2'b01);
    wire needs_mem    = mem_write | is_load;

    // ------------------------------------------------------------
    // Next-state logic - purely handshake driven, no cycle counting
    // ------------------------------------------------------------
    always @(*) begin
        case (state)
            S_FETCH:    state_next = imem_valid ? S_EXEC : S_FETCH;
            S_EXEC:     state_next = needs_mem ? S_MEM_WAIT : S_FETCH;
            S_MEM_WAIT: state_next = dmem_done ? S_FETCH : S_MEM_WAIT;
            default:    state_next = S_FETCH;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) state <= S_FETCH;
        else        state <= state_next;
    end

    // An instruction "completes" (writes back / advances pc) on:
    //  - S_EXEC, for instructions that touch no memory
    //  - S_MEM_WAIT, exactly on the cycle dmem_done pulses
    wire instr_complete = (state == S_EXEC && !needs_mem) ||
                           (state == S_MEM_WAIT && dmem_done);

    // ------------------------------------------------------------
    // Register file + immediate
    // ------------------------------------------------------------
    wire [31:0] rd1, rd2, imm, result;
    wire        rf_we = reg_write && instr_complete;

    reg_file u_regs (
        .clk(clk), .we(rf_we),
        .ra1(rs1_a), .ra2(rs2_a), .wa(rd_a), .wd(result),
        .rd1(rd1), .rd2(rd2)
    );

    imm_gen u_imm (.instr(instr), .imm(imm));

    // ------------------------------------------------------------
    // ALU operand muxes
    // ------------------------------------------------------------
    reg [31:0] alu_a;
    always @(*) begin
        case (alu_src_a)
            2'b00: alu_a = rd1;
            2'b01: alu_a = pc;
            2'b10: alu_a = 32'd0;
            default: alu_a = rd1;
        endcase
    end
    wire [31:0] alu_b = alu_src_b ? imm : rd2;

    wire [31:0] alu_result;
    wire        alu_zero, alu_lt, alu_ltu;

    alu u_alu (
        .a(alu_a), .b(alu_b), .alu_ctrl(alu_ctrl),
        .result(alu_result), .zero(alu_zero), .lt(alu_lt), .ltu(alu_ltu)
    );

    // ------------------------------------------------------------
    // Branch / jump target adder (parallel to main ALU)
    // ------------------------------------------------------------
    wire [31:0] branch_target = pc + imm;
    wire [31:0] jalr_target   = (rd1 + imm) & ~32'd1;

    reg branch_taken;
    always @(*) begin
        case (funct3)
            3'b000: branch_taken = alu_zero;          // beq
            3'b001: branch_taken = ~alu_zero;         // bne
            3'b100: branch_taken = alu_lt;             // blt
            3'b101: branch_taken = ~alu_lt;            // bge
            3'b110: branch_taken = alu_ltu;            // bltu
            3'b111: branch_taken = ~alu_ltu;           // bgeu
            default: branch_taken = 1'b0;
        endcase
    end

    wire pc_src = jump | (branch & branch_taken);

    assign pc_next = jump_reg ? jalr_target :
                      pc_src  ? branch_target :
                                pc_plus4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) pc <= 32'd0;
        else if (instr_complete) pc <= pc_next;
    end

    // ------------------------------------------------------------
    // Data memory / GPIO request strobes.
    //  - Pulse exactly once, for the single S_EXEC cycle of an
    //    instruction that needs memory. The bridge latches this
    //    "start" pulse and independently runs however many AXI4-Lite
    //    cycles are needed; dmem_addr/dmem_wdata stay stable (driven
    //    from alu_result/rd2, which don't change until instr_complete)
    //    for as long as the bridge needs them.
    //  - Must NOT assert during S_FETCH, where 'instr' still holds a
    //    stale value left over until imem_valid next pulses.
    // ------------------------------------------------------------
    assign dmem_addr  = alu_result;
    assign dmem_wdata = rd2;
    assign dmem_we    = mem_write && (state == S_EXEC);
    assign dmem_re    = is_load   && (state == S_EXEC);

    // ------------------------------------------------------------
    // Writeback mux
    // ------------------------------------------------------------
    reg [31:0] result_r;
    always @(*) begin
        case (result_src)
            2'b00: result_r = alu_result;
            2'b01: result_r = dmem_rdata;   // valid: dmem_done just pulsed
            2'b10: result_r = pc_plus4;
            default: result_r = alu_result;
        endcase
    end
    assign result = result_r;

endmodule
