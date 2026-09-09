// -----------------------------------------------------------------------
// cpu_core_pipeline.v - Classic 5-stage RV32I pipeline: IF | ID | EX | MEM | WB
// -----------------------------------------------------------------------
module cpu_core_pipeline #(
    parameter ID_WIDTH = 4,
    // The BTB/BHT implementation is retained for future performance work,
    // but is disabled by default for the review build.  A deterministic
    // not-taken front end is safer for this timing-constrained FPGA demo:
    // taken branches are still corrected in EX, while speculative BTB
    // targets cannot redirect the fetch stream before validation.
    parameter ENABLE_BRANCH_PREDICTOR = 1'b0
) (
    input  wire clk,
    input  wire rst_n,

    // ---- Full AXI4 instruction port (read-only) ----
    output wire [ID_WIDTH-1:0] M_I_ARID,
    output wire [31:0]         M_I_ARADDR,
    output wire [7:0]          M_I_ARLEN,
    output wire [2:0]          M_I_ARSIZE,
    output wire [1:0]          M_I_ARBURST,
    output wire                M_I_ARLOCK,
    output wire [3:0]          M_I_ARCACHE,
    output wire [2:0]          M_I_ARPROT,
    output wire [3:0]          M_I_ARQOS,
    output wire                M_I_ARVALID,
    input  wire                M_I_ARREADY,
    input  wire [ID_WIDTH-1:0] M_I_RID,
    input  wire [31:0]         M_I_RDATA,
    input  wire [1:0]          M_I_RRESP,
    input  wire                M_I_RLAST,
    input  wire                M_I_RVALID,
    output wire                M_I_RREADY,

    // ---- Full AXI4 data port (read/write, via axi4_data_master) ----
    output wire [31:0] M_D_AWADDR,
    output wire [7:0]  M_D_AWLEN,
    output wire [2:0]  M_D_AWSIZE,
    output wire [1:0]  M_D_AWBURST,
    output wire        M_D_AWVALID,
    input  wire        M_D_AWREADY,
    output wire [31:0] M_D_WDATA,
    output wire [3:0]  M_D_WSTRB,
    output wire        M_D_WLAST,
    output wire        M_D_WVALID,
    input  wire        M_D_WREADY,
    input  wire [1:0]  M_D_BRESP,
    input  wire        M_D_BVALID,
    output wire        M_D_BREADY,
    input  wire [ID_WIDTH-1:0] M_D_BID,

    // External Interrupts
    input  wire        ext_irq,
    input  wire        tmr_irq,

    output wire [31:0] M_D_ARADDR,
    output wire [7:0]  M_D_ARLEN,
    output wire [2:0]  M_D_ARSIZE,
    output wire [1:0]  M_D_ARBURST,
    output wire        M_D_ARVALID,
    input  wire        M_D_ARREADY,
    input  wire [31:0] M_D_RDATA,
    input  wire [1:0]  M_D_RRESP,
    input  wire        M_D_RLAST,
    input  wire        M_D_RVALID,
    output wire        M_D_RREADY,

    // ---- Performance counters ----
    output wire [63:0] cycle_count,
    output wire [63:0] instr_count
);

    // =====================================================================
    // Global signals & AXI4 defaults
    // =====================================================================
    assign M_I_ARID    = {ID_WIDTH{1'b0}};
    assign M_I_ARLOCK  = 1'b0;
    assign M_I_ARCACHE = 4'b0011;
    assign M_I_ARPROT  = 3'b000;
    assign M_I_ARQOS   = 4'b0000;

    wire load_use_hazard, mem_busy, ex_flush;
    wire [31:0] ex_flush_target;
    wire stall_for_mul_div;
    wire trap_take, mret_take;
    wire [31:0] trap_target;
    reg [31:0] idex_pc;

    wire pipeline_stall = load_use_hazard | mem_busy | stall_for_mul_div;
    wire stall_idex_exmem = mem_busy | stall_for_mul_div;
    
    // =====================================================================
    // IF Stage
    // =====================================================================
    reg [31:0] pc, ar_pc_reg;
    reg if_pending, discard_inflight;
    
    // Review-build fetch: one outstanding single-beat read.  The original
    // cache front end could leave fall-through instructions in flight across
    // a taken branch; the simple handshake below makes fetch ordering
    // explicit and is ample for this 12.5 MHz / 4 KB demo image.
    wire ar_fire = M_I_ARVALID && M_I_ARREADY;
    wire r_fire  = M_I_RVALID && M_I_RREADY;
    wire if_fire = r_fire && !pipeline_stall && !trap_take && !mret_take && !ex_flush;
    
    // PC holds automatically if if_fire is 0.
    // IF/ID register should only hold if the pipeline below it is stalled.
    wire stall_ifid = pipeline_stall;

    assign M_I_ARADDR  = pc;
    assign M_I_ARLEN   = 8'd0;
    assign M_I_ARSIZE  = 3'b010;
    assign M_I_ARBURST = 2'b01;
    assign M_I_ARVALID = !if_pending && !pipeline_stall && !trap_take && !mret_take && !ex_flush;
    assign M_I_RREADY  = if_pending && !pipeline_stall;

    // Branch Predictor Integration
    wire        if_pred_taken;
    wire [31:0] if_pred_target;
    wire        if_pred_valid;

    // Signals from EX stage for branch predictor training
    wire        ex_update_en;
    wire [31:0] ex_actual_target;
    wire        ex_actual_taken;
    wire        ex_is_branch;

    branch_predictor u_bp (
        .clk(clk), .rst_n(rst_n),
        .pc(pc),
        .pred_taken(if_pred_taken),
        .pred_target(if_pred_target),
        .pred_valid(if_pred_valid),
        .update_en(ex_update_en),
        .update_pc(idex_pc),
        .update_target(ex_actual_target),
        .update_taken(ex_actual_taken),
        .update_is_branch(ex_is_branch)
    );

    wire [31:0] pc_plus4 = pc + 32'd4;
    // On trap or mret, take trap_target. Else on EX flush, correct PC. Else use predictor.
    wire [31:0] pc_fetch_next = (trap_take | mret_take) ? trap_target :
                                ex_flush ? ex_flush_target :
                                ((ENABLE_BRANCH_PREDICTOR && if_pred_valid && if_pred_taken) ?
                                 if_pred_target : pc_plus4);

    // IF/ID pipeline register
    reg        ifid_valid;
    reg [31:0] ifid_pc, ifid_pc_plus4, ifid_instr;
    
    // Prediction tracking
    reg        ifid_pred_taken;
    reg [31:0] ifid_pred_target;
    reg        ifid_pred_valid;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc <= 32'd0;
            ar_pc_reg <= 32'd0;
            if_pending <= 1'b0;
            discard_inflight <= 1'b0;
            ifid_valid <= 1'b0;
            ifid_pc <= 32'd0;
            ifid_pc_plus4 <= 32'd0;
            ifid_instr <= 32'd0;
            ifid_pred_taken <= 1'b0;
            ifid_pred_target <= 32'd0;
            ifid_pred_valid <= 1'b0;
        end else if (ex_flush | trap_take | mret_take) begin
            // Redirect immediately.  If an old read is outstanding, consume
            // and discard its response before issuing the target fetch.
            pc <= (trap_take | mret_take) ? trap_target : ex_flush_target;
            if_pending <= if_pending && !r_fire;
            discard_inflight <= if_pending && !r_fire;
            ifid_valid <= 1'b0;
        end else if (r_fire) begin
            if_pending <= 1'b0;
            if (discard_inflight) begin
                discard_inflight <= 1'b0;
                ifid_valid <= 1'b0;
            end else if (if_fire) begin
                pc <= ar_pc_reg + 32'd4;
                ifid_valid <= 1'b1;
                ifid_pc <= ar_pc_reg;
                ifid_pc_plus4 <= ar_pc_reg + 32'd4;
                ifid_instr <= M_I_RDATA;
                ifid_pred_taken <= 1'b0;
                ifid_pred_target <= 32'd0;
                ifid_pred_valid <= 1'b0;
            end
        end else if (ar_fire) begin
            if_pending <= 1'b1;
            ar_pc_reg <= pc;
            // The current IF/ID instruction is consumed by ID on this edge;
            // invalidate it while the next single-beat read is in flight.
            // Without this handshake the same instruction is injected into
            // ID/EX for every wait cycle, duplicating branches/stores.
            ifid_valid <= 1'b0;
        end else if (stall_ifid) begin
            // hold
        end else if (if_fire) begin
            // Kept for completeness; direct fetch normally takes the r_fire path.
            ifid_valid <= 1'b1;
            ifid_pc <= ar_pc_reg;
            ifid_pc_plus4 <= ar_pc_reg + 32'd4;
            ifid_instr <= M_I_RDATA;
        end else begin
            ifid_valid <= 1'b0;
        end
    end

    // =====================================================================
    // ID Stage
    // =====================================================================
    wire [31:0] id_instr = ifid_instr;
    wire [4:0]  id_rd_a  = id_instr[11:7], id_rs1_a = id_instr[19:15], id_rs2_a = id_instr[24:20];
    
    wire id_reg_write, id_mem_write, id_branch, id_jump, id_jump_reg, id_alu_src_b, id_mem_read, id_uses_rs1, id_uses_rs2, id_mul_div;
    wire id_csr_we, id_is_mret, id_is_ecall;
    wire [1:0] id_result_src, id_alu_src_a;
    wire [3:0] id_alu_ctrl;

    control_unit u_ctrl (
        .opcode(id_instr[6:0]), .funct3(id_instr[14:12]), .funct7(id_instr[31:25]),
        .reg_write(id_reg_write), .mem_write(id_mem_write), .result_src(id_result_src),
        .alu_src_a(id_alu_src_a), .alu_src_b(id_alu_src_b), .branch(id_branch),
        .jump(id_jump), .jump_reg(id_jump_reg), .alu_ctrl(id_alu_ctrl),
        .mem_read(id_mem_read), .uses_rs1(id_uses_rs1), .uses_rs2(id_uses_rs2),
        .mul_div(id_mul_div),
        .csr_we(id_csr_we), .is_mret(id_is_mret), .is_ecall(id_is_ecall)
    );

    wire [31:0] id_rd1, id_rd2, id_imm;
    imm_gen u_imm (.instr(id_instr), .imm(id_imm));

    reg        memwb_valid;
    reg [31:0] memwb_result;
    reg [4:0]  memwb_rd_a;
    reg        memwb_reg_write;

    reg_file u_regs (
        .clk(clk), .we(memwb_reg_write & memwb_valid),
        .ra1(id_rs1_a), .ra2(id_rs2_a), .wa(memwb_rd_a), .wd(memwb_result),
        .rd1(id_rd1), .rd2(id_rd2)
    );

    wire id_valid = ifid_valid;

    // ID/EX pipeline register
    reg        idex_valid, idex_reg_write, idex_mem_write, idex_branch, idex_jump, idex_jump_reg, idex_alu_src_b;
    reg [1:0]  idex_alu_src_a, idex_result_src;
    reg [3:0]  idex_alu_ctrl;
    reg [2:0]  idex_funct3;
    reg [4:0]  idex_rs1_a, idex_rs2_a, idex_rd_a;
    reg [31:0] idex_pc_plus4, idex_rd1, idex_rd2, idex_imm;
    reg        idex_mul_div;
    reg        idex_pred_taken, idex_pred_valid;
    reg [31:0] idex_pred_target;
    reg        idex_csr_we, idex_is_mret, idex_is_ecall;

    wire idex_is_load = idex_valid && (idex_result_src == 2'b01);
    assign load_use_hazard = idex_is_load && (idex_rd_a != 5'd0) &&
                             ((id_uses_rs1 && idex_rd_a == id_rs1_a) ||
                              (id_uses_rs2 && idex_rd_a == id_rs2_a));

    // WB write-back bypass: detect if WB is writing to a register we hold in ID/EX
    wire wb_writing = memwb_valid && memwb_reg_write && (memwb_rd_a != 5'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idex_valid <= 1'b0; idex_reg_write <= 1'b0; idex_mem_write <= 1'b0;
            idex_branch <= 1'b0; idex_jump <= 1'b0; idex_jump_reg <= 1'b0;
            idex_pc <= 32'd0; idex_pc_plus4 <= 32'd0; idex_rd1 <= 32'd0; idex_rd2 <= 32'd0; idex_imm <= 32'd0;
            idex_rs1_a <= 5'd0; idex_rs2_a <= 5'd0; idex_rd_a <= 5'd0; idex_funct3 <= 3'd0;
            idex_alu_ctrl <= 4'd0; idex_alu_src_a <= 2'd0; idex_alu_src_b <= 1'b0; idex_result_src <= 2'd0;
            idex_mul_div <= 1'b0; idex_pred_taken <= 1'b0; idex_pred_valid <= 1'b0; idex_pred_target <= 32'd0;
            idex_csr_we <= 1'b0; idex_is_mret <= 1'b0; idex_is_ecall <= 1'b0;
        end else if (!stall_idex_exmem) begin
            if (ex_flush | load_use_hazard | trap_take) begin
                idex_valid <= 1'b0; idex_reg_write <= 1'b0; idex_mem_write <= 1'b0;
                idex_branch <= 1'b0; idex_jump <= 1'b0; idex_mul_div <= 1'b0;
                idex_csr_we <= 1'b0; idex_is_mret <= 1'b0; idex_is_ecall <= 1'b0;
            end else begin
                idex_valid <= id_valid;
                idex_pc <= ifid_pc; idex_pc_plus4 <= ifid_pc_plus4;
                idex_rd1 <= id_rd1; idex_rd2 <= id_rd2; idex_imm <= id_imm;
                idex_rs1_a <= id_rs1_a; idex_rs2_a <= id_rs2_a; idex_rd_a <= id_rd_a;
                idex_funct3 <= id_instr[14:12];
                idex_alu_ctrl <= id_alu_ctrl; idex_alu_src_a <= id_alu_src_a;
                idex_alu_src_b <= id_alu_src_b; idex_result_src <= id_result_src;
                idex_reg_write <= id_reg_write & id_valid; idex_mem_write <= id_mem_write & id_valid;
                idex_branch <= id_branch & id_valid; idex_jump <= id_jump & id_valid; idex_jump_reg <= id_jump_reg;
                idex_mul_div <= id_mul_div & id_valid;
                idex_pred_taken <= ifid_pred_taken;
                idex_pred_target <= ifid_pred_target;
                idex_pred_valid <= ifid_pred_valid;
                idex_csr_we <= id_csr_we & id_valid;
                idex_is_mret <= id_is_mret & id_valid;
                idex_is_ecall <= id_is_ecall & id_valid;
            end
        end else begin
            // Pipeline is stalled — but if WB is writing to a register we need,
            // update the latched value so it's correct when the stall clears.
            // This prevents data loss when memwb_valid goes low during long stalls.
            if (wb_writing && memwb_rd_a == idex_rs1_a)
                idex_rd1 <= memwb_result;
            if (wb_writing && memwb_rd_a == idex_rs2_a)
                idex_rd2 <= memwb_result;
        end
    end

    // =====================================================================
    // EX Stage
    // =====================================================================
    reg        exmem_valid, exmem_reg_write, exmem_mem_write;
    reg [31:0] exmem_exec_result, exmem_store_data, exmem_alu_result_addr;
    reg [4:0]  exmem_rd_a;
    reg [2:0]  exmem_funct3;
    reg [1:0]  exmem_result_src;

    wire exmem_is_load = exmem_valid && (exmem_result_src == 2'b01);
    wire exmem_fwd_ok = exmem_valid && exmem_reg_write && (exmem_rd_a != 5'd0) && !exmem_is_load;
    wire memwb_fwd_ok = memwb_valid && memwb_reg_write && (memwb_rd_a != 5'd0);

    wire [1:0] fwd_a = (exmem_fwd_ok && (exmem_rd_a == idex_rs1_a)) ? 2'b10 : 
                       (memwb_fwd_ok && (memwb_rd_a == idex_rs1_a)) ? 2'b01 : 2'b00;
    wire [1:0] fwd_b = (exmem_fwd_ok && (exmem_rd_a == idex_rs2_a)) ? 2'b10 : 
                       (memwb_fwd_ok && (memwb_rd_a == idex_rs2_a)) ? 2'b01 : 2'b00;

    wire [31:0] fwd_rs1 = (fwd_a == 2'b10) ? exmem_exec_result : (fwd_a == 2'b01) ? memwb_result : idex_rd1;
    wire [31:0] fwd_rs2 = (fwd_b == 2'b10) ? exmem_exec_result : (fwd_b == 2'b01) ? memwb_result : idex_rd2;

    wire [31:0] ex_alu_a = (idex_alu_src_a == 2'b01) ? idex_pc : (idex_alu_src_a == 2'b10) ? 32'd0 : fwd_rs1;
    wire [31:0] ex_alu_b = idex_alu_src_b ? idex_imm : fwd_rs2;
    wire [31:0] ex_alu_result;
    wire ex_zero, ex_lt, ex_ltu;

    alu u_alu (.a(ex_alu_a), .b(ex_alu_b), .alu_ctrl(idex_alu_ctrl), .result(ex_alu_result), .zero(ex_zero), .lt(ex_lt), .ltu(ex_ltu));

    reg ex_branch_taken_final;
    always @(*) begin
        case (idex_funct3)
            3'b000: ex_branch_taken_final = ex_zero;
            3'b001: ex_branch_taken_final = ~ex_zero;
            3'b100: ex_branch_taken_final = ex_lt;
            3'b101: ex_branch_taken_final = ~ex_lt;
            3'b110: ex_branch_taken_final = ex_ltu;
            3'b111: ex_branch_taken_final = ~ex_ltu;
            default: ex_branch_taken_final = 1'b0;
        endcase
    end

    // Branch Predictor Validation & Flush Logic
    assign ex_is_branch = idex_valid && (idex_jump || idex_branch);
    assign ex_actual_taken = idex_jump || (idex_branch && ex_branch_taken_final);
    assign ex_actual_target = idex_jump_reg ? ((fwd_rs1 + idex_imm) & ~32'd1) : (idex_pc + idex_imm);

    wire ex_pred_taken = ENABLE_BRANCH_PREDICTOR && idex_pred_valid && idex_pred_taken;
    wire ex_mispredict = ex_is_branch && ((ex_pred_taken != ex_actual_taken) || (ex_actual_taken && (idex_pred_target != ex_actual_target)));
    
    assign ex_flush = idex_valid && !stall_idex_exmem && ex_mispredict && !trap_take;
    assign ex_flush_target = ex_actual_taken ? ex_actual_target : idex_pc_plus4;
    assign ex_update_en = ENABLE_BRANCH_PREDICTOR && idex_valid && !stall_idex_exmem && ex_is_branch && !trap_take;

    // MUL/DIV Integration
    wire mul_div_done, mul_div_busy;
    wire [31:0] mul_div_result;

    reg mul_div_done_latched;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) mul_div_done_latched <= 1'b0;
        else if (!stall_idex_exmem) mul_div_done_latched <= 1'b0;
        else if (mul_div_done) mul_div_done_latched <= 1'b1;
    end

    wire mul_div_ready = mul_div_done || mul_div_done_latched;
    wire mul_div_start = idex_valid && idex_mul_div && !mul_div_busy && !mul_div_ready;
    assign stall_for_mul_div = idex_valid && idex_mul_div && !mul_div_ready;

    mul_div_unit u_muldiv (
        .clk(clk), .rst_n(rst_n),
        .start(mul_div_start),
        .op(idex_funct3),
        .a(fwd_rs1), .b(fwd_rs2),
        .result(mul_div_result),
        .done(mul_div_done),
        .busy(mul_div_busy)
    );

    // CSR Unit Integration
    wire [31:0] csr_rdata;
    wire [31:0] csr_wdata_in = idex_funct3[2] ? {27'd0, idex_rs1_a} : fwd_rs1;
    wire [3:0]  ex_cause = idex_is_ecall ? 4'd11 : 4'd0; // ecall from M-mode is cause 11

    csr u_csr (
        .clk(clk),
        .rst_n(rst_n),
        .csr_addr(idex_imm[11:0]),
        .csr_we(idex_csr_we && !stall_idex_exmem),
        .csr_op(idex_funct3[1:0]),
        .csr_wdata(csr_wdata_in),
        .csr_rdata(csr_rdata),
        .commit_pc(idex_pc),
        .is_exception(idex_is_ecall && idex_valid && !stall_idex_exmem),
        .ex_cause(ex_cause),
        .mret_exec(idex_is_mret && idex_valid && !stall_idex_exmem),
        .ext_irq(ext_irq),
        .tmr_irq(tmr_irq),
        .trap_take(trap_take),
        .mret_take(mret_take),
        .trap_target(trap_target)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            exmem_valid <= 1'b0; exmem_reg_write <= 1'b0; exmem_mem_write <= 1'b0;
            exmem_exec_result <= 32'd0; exmem_store_data <= 32'd0; exmem_alu_result_addr <= 32'd0;
            exmem_rd_a <= 5'd0; exmem_funct3 <= 3'd0; exmem_result_src <= 2'd0;
        end else if (!stall_idex_exmem) begin
            exmem_valid <= idex_valid && !trap_take && !mret_take;
            exmem_exec_result <= idex_csr_we ? csr_rdata :
                                 idex_mul_div ? mul_div_result :
                                 (idex_result_src == 2'b10) ? idex_pc_plus4 : ex_alu_result;
            exmem_store_data <= fwd_rs2;
            exmem_alu_result_addr <= ex_alu_result;
            exmem_rd_a <= idex_rd_a;
            exmem_funct3 <= idex_funct3;
            exmem_reg_write <= idex_reg_write;
            exmem_mem_write <= idex_mem_write;
            exmem_result_src <= idex_result_src;
        end
    end

    // =====================================================================
    // MEM Stage
    // =====================================================================
    wire exmem_needs_mem = exmem_valid && (exmem_mem_write || exmem_is_load);
    reg  mem_txn_started;
    
    wire mem_we = exmem_valid && exmem_mem_write && !mem_txn_started;
    wire mem_re = exmem_valid && exmem_is_load && !mem_txn_started;
    wire [31:0] mem_rdata_w;
    wire mem_done_w;


    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) mem_txn_started <= 1'b0;
        else if (mem_done_w) mem_txn_started <= 1'b0;
        else if (mem_we || mem_re) mem_txn_started <= 1'b1;
    end

    assign mem_busy = exmem_needs_mem && !mem_done_w && (mem_txn_started || mem_we || mem_re);

    wire [31:0] mem_wdata_aligned = 
        (exmem_funct3[1:0] == 2'b00) ? {4{exmem_store_data[7:0]}} :
        (exmem_funct3[1:0] == 2'b01) ? {2{exmem_store_data[15:0]}} :
                                       exmem_store_data;
                                       
    wire [3:0] mem_wstrb = 
        (exmem_funct3[1:0] == 2'b00) ? (4'b0001 << exmem_alu_result_addr[1:0]) :
        (exmem_funct3[1:0] == 2'b01) ? (exmem_alu_result_addr[1] ? 4'b1100 : 4'b0011) :
                                       4'b1111;

    wire cache_hit, cache_miss;
    l1_dcache #(
        .NUM_SETS(16), .WORDS_PER_LINE(4), .NUM_WAYS(2), .ID_WIDTH(ID_WIDTH)
    ) u_dcache (
        .clk(clk), .rst_n(rst_n), .flush(1'b0),
        .cpu_addr(exmem_alu_result_addr), .cpu_wdata(mem_wdata_aligned),
        .cpu_wstrb(mem_wstrb),
        .cpu_we(mem_we), .cpu_re(mem_re),
        .cpu_rdata(mem_rdata_w), .cpu_done(mem_done_w),
        .cpu_hit(cache_hit), .cpu_miss(cache_miss),
        
        .M_AWID(), .M_AWADDR(M_D_AWADDR), .M_AWLEN(M_D_AWLEN), .M_AWSIZE(M_D_AWSIZE), .M_AWBURST(M_D_AWBURST),
        .M_AWLOCK(), .M_AWCACHE(), .M_AWPROT(), .M_AWQOS(),
        .M_AWVALID(M_D_AWVALID), .M_AWREADY(M_D_AWREADY),
        .M_WDATA(M_D_WDATA), .M_WSTRB(M_D_WSTRB), .M_WLAST(M_D_WLAST), .M_WVALID(M_D_WVALID), .M_WREADY(M_D_WREADY),
        .M_BID(M_D_BID), .M_BRESP(M_D_BRESP), .M_BVALID(M_D_BVALID), .M_BREADY(M_D_BREADY),
        .M_ARID(), .M_ARADDR(M_D_ARADDR), .M_ARLEN(M_D_ARLEN), .M_ARSIZE(M_D_ARSIZE), .M_ARBURST(M_D_ARBURST),
        .M_ARLOCK(), .M_ARCACHE(), .M_ARPROT(), .M_ARQOS(),
        .M_ARVALID(M_D_ARVALID), .M_ARREADY(M_D_ARREADY),
        .M_RID({ID_WIDTH{1'b0}}), .M_RDATA(M_D_RDATA), .M_RRESP(M_D_RRESP), .M_RLAST(M_D_RLAST), .M_RVALID(M_D_RVALID), .M_RREADY(M_D_RREADY)
    );

    wire [1:0] load_byte_off = exmem_alu_result_addr[1:0];
    wire [7:0] load_byte = mem_rdata_w >> (load_byte_off * 8);
    wire [15:0] load_half = exmem_alu_result_addr[1] ? mem_rdata_w[31:16] : mem_rdata_w[15:0];

    wire [31:0] load_result = 
        (exmem_funct3 == 3'b000) ? {{24{load_byte[7]}}, load_byte} :
        (exmem_funct3 == 3'b001) ? {{16{load_half[15]}}, load_half} :
        (exmem_funct3 == 3'b010) ? mem_rdata_w :
        (exmem_funct3 == 3'b100) ? {24'd0, load_byte} :
        (exmem_funct3 == 3'b101) ? {16'd0, load_half} :
                                   mem_rdata_w;

    // =====================================================================
    // WB Stage & Performance Counters
    // =====================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            memwb_valid <= 1'b0;
            memwb_result <= 32'd0;
            memwb_rd_a <= 5'd0;
            memwb_reg_write <= 1'b0;
        end else if (exmem_valid && (!exmem_needs_mem || mem_done_w)) begin
            memwb_valid <= 1'b1;
            memwb_result <= exmem_is_load ? load_result : exmem_exec_result;
            memwb_rd_a <= exmem_rd_a;
            memwb_reg_write <= exmem_reg_write;
        end else begin
            memwb_valid <= 1'b0;
        end
    end

    reg [63:0] perf_cycle, perf_instr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_cycle <= 64'd0;
            perf_instr <= 64'd0;
        end else begin
            perf_cycle <= perf_cycle + 64'd1;
            if (memwb_valid) begin
                perf_instr <= perf_instr + 64'd1;
                if (perf_instr > 5000000) $display("[%0t] CPU Retired Instruction #%0d, pc=%x", $time, perf_instr, pc); // print near end
            end
        end
    end
    
    assign cycle_count = perf_cycle;
    assign instr_count = perf_instr;

endmodule
