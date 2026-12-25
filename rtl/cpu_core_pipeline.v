// =============================================================================
// Module Name:   cpu_core_pipeline
// Subsystem:     CPU Core Pipeline / Central Processing Unit
// Architecture:  5-Stage Pipelined RV32IM RISC-V Processor Core (IF-ID-EX-MEM-WB)
// Purpose:       Serves as the high-performance processor core in the SoC.
//                Implements the classic 5-stage RISC-V pipeline with full data
//                forwarding, load-use hazard interlocks, branch prediction with
//                mispredict recovery, RV32M hardware math acceleration, machine-mode
//                privileged CSR trap/interrupt management, split Harvard L1
//                instruction and data caches with AXI4 master burst refill ports,
//                and custom instruction extensions for NPU coprocessor control.
// Clock/Reset:   - clk:   Core system clock
//                - rst_n: Asynchronous active-low reset
// Interfaces:    - AXI4 Instruction Master (Read-only burst refill via L1 I-Cache)
//                - AXI4 Data Master (Read/write burst refill & MMIO via L1 D-Cache)
//                - External Interrupts (ext_irq, tmr_irq)
//                - Custom Coprocessor / NPU Trigger Interface
//                - 64-bit Hardware Performance Counters (cycle_count, instr_count)
// Low power:     WFI (0x10500073) parks the hart: fetch stops, bubbles are
//                inserted, and once the pipeline has drained the whole core
//                is clock-gated (FPGA: clock enable = stall, no gated clock;
//                `NRV_ASIC: latch-based ICG on the core clock). The hart
//                wakes when |(mip & mie) != 0 (even with mstatus.MIE = 0);
//                the interrupt, if taken, has mepc = WFI + 4 (precise).
//                halt_req (PMU) parks the hart the same way.
// Parameters:    - ID_WIDTH: AXI transaction ID bus width (default 4)
//                - ENABLE_BRANCH_PREDICTOR: Enables dynamic BTB/BHT prediction (default 0)
//                - CACHE_SETS: Number of sets in L1 I/D caches (default 16)
//                - CACHE_WAYS: Associativity ways in L1 I/D caches (default 2)
// =============================================================================

`timescale 1ns/1ps

module cpu_core_pipeline #(
    parameter ID_WIDTH                 = 4,    // AXI transaction ID bit width
    // Trains the BTB/BHT only: its prediction is not connected to the fetch stage, so 1 changes nothing but area.
    parameter ENABLE_BRANCH_PREDICTOR = 1'b0,
    parameter CACHE_SETS              = 16,   // Sets per L1 cache instance
    parameter CACHE_WAYS              = 2,    // Ways per L1 cache set
    parameter [31:0] HART_ID          = 32'd0 // Value of the mhartid CSR (0 = boot hart)
) (
    input  wire        clk,   // Core system clock
    input  wire        rst_n, // Asynchronous active-low reset

    // =========================================================================
    // AXI4 Instruction Port (Read-Only via L1 Instruction Cache)
    // =========================================================================
    output wire [ID_WIDTH-1:0] M_I_ARID,    // Instruction read address ID
    output wire [31:0]         M_I_ARADDR,  // Instruction read burst address
    output wire [7:0]          M_I_ARLEN,   // Instruction burst beat length
    output wire [2:0]          M_I_ARSIZE,  // Instruction beat transfer size
    output wire [1:0]          M_I_ARBURST, // Instruction burst type (INCR)
    output wire                M_I_ARLOCK,  // Instruction lock signal
    output wire [3:0]          M_I_ARCACHE, // Instruction cache attributes
    output wire [2:0]          M_I_ARPROT,  // Instruction protection flags
    output wire [3:0]          M_I_ARQOS,   // Instruction QoS attributes
    output wire                M_I_ARVALID, // Instruction read address valid
    input  wire                M_I_ARREADY, // Instruction read address ready
    input  wire [ID_WIDTH-1:0] M_I_RID,     // Instruction read data ID
    input  wire [31:0]         M_I_RDATA,   // Instruction read data payload
    input  wire [1:0]          M_I_RRESP,   // Instruction read response status
    input  wire                M_I_RLAST,   // Instruction burst last beat indicator
    input  wire                M_I_RVALID,  // Instruction read data valid
    output wire                M_I_RREADY,  // Instruction read data ready

    // =========================================================================
    // AXI4 Data Port (Read/Write via L1 Data Cache & MMIO Bypass)
    // =========================================================================
    output wire [31:0]         M_D_AWADDR,  // Data write address
    output wire [7:0]          M_D_AWLEN,   // Data write burst length
    output wire [2:0]          M_D_AWSIZE,  // Data write beat size
    output wire [1:0]          M_D_AWBURST, // Data write burst type
    output wire                M_D_AWVALID, // Data write address valid
    input  wire                M_D_AWREADY, // Data write address ready
    output wire [31:0]         M_D_WDATA,   // Data write data payload
    output wire [3:0]          M_D_WSTRB,   // Data write byte enable strobes
    output wire                M_D_WLAST,   // Data write burst last indicator
    output wire                M_D_WVALID,  // Data write data valid
    input  wire                M_D_WREADY,  // Data write data ready
    input  wire [1:0]          M_D_BRESP,   // Data write response status
    input  wire                M_D_BVALID,  // Data write response valid
    output wire                M_D_BREADY,  // Data write response ready
    input  wire [ID_WIDTH-1:0] M_D_BID,     // Data write response ID

    output wire [31:0]         M_D_ARADDR,  // Data read address
    output wire [7:0]          M_D_ARLEN,   // Data read burst length
    output wire [2:0]          M_D_ARSIZE,  // Data read beat size
    output wire [1:0]          M_D_ARBURST, // Data read burst type
    output wire                M_D_ARVALID, // Data read address valid
    input  wire                M_D_ARREADY, // Data read address ready
    input  wire [31:0]         M_D_RDATA,   // Data read data payload
    input  wire [1:0]          M_D_RRESP,   // Data read response status
    input  wire                M_D_RLAST,   // Data read burst last indicator
    input  wire                M_D_RVALID,  // Data read data valid
    output wire                M_D_RREADY,  // Data read data ready

    // =========================================================================
    // Hardware Interrupt Lines
    // =========================================================================
    input  wire                ext_irq,     // External peripheral interrupt
    input  wire                tmr_irq,     // Core timer interrupt
    input  wire                dma_busy,    // a DMA transfer is running or about to start (npu.wait)
    
    // =========================================================================
    // Custom Coprocessor (NPU DMA & Barrier) Hardware Triggers
    // =========================================================================
    output wire                npu_start_pulse, // Pulse triggering NPU computation / DMA transfer
    output wire                npu_swap_pulse,  // Pulse swapping double-buffered ping-pong banks
    output wire [31:0]         custom_dma_src,  // Latched DMA source memory address
    output wire [31:0]         custom_dma_dst,  // Latched DMA destination memory address
    output wire [31:0]         custom_dma_cfg,  // Latched DMA configuration / byte count

    // =========================================================================
    // Hardware Performance Counters
    // =========================================================================
    output wire [63:0]         cycle_count,     // Total active elapsed clock cycles
    output wire [63:0]         instr_count,     // Total committed/retired instructions

    // =========================================================================
    // Low-power interface (Dec 2026, see "Low power: WFI" below)
    // =========================================================================
    input  wire                halt_req,        // 1 = park the hart like WFI (PMU clock-enable off)
    output wire                sleeping,        // hart is in WFI sleep or halted (front end stopped)
    output wire                clk_gated        // core clock enable is low this cycle (pipeline quiescent)
);

    // =========================================================================
    // Global Static Bus Attributes & Pipeline Stall / Interlock Controls
    // =========================================================================
    // FIX (Dec 2026): ARID/ARCACHE/ARPROT/ARQOS used to be assigned here AND
    // driven by u_icache's output ports (multiple drivers on the same nets;
    // Yosys rejects it, other tools may silently merge). The I-cache drives
    // them; only ARLOCK (left open on the cache) is tied here.
    assign M_I_ARLOCK  = 1'b0;

    // 64-bit performance counters (also readable as mcycle/minstret CSRs)
    reg [63:0] perf_cycle, perf_instr;

    // Pipeline stall and hazard resolution wires
    wire load_use_hazard;     // Load-to-use data dependency hazard detected in ID stage
    wire mem_busy;            // Memory stage awaiting L1 D-Cache miss refill or writeback
    wire ex_flush;            // Branch misprediction detected in EX stage requiring pipeline flush
    wire [31:0] ex_flush_target;
    wire stall_for_mul_div;   // Multicycle integer divider busy in EX stage
    wire trap_take;           // Trap/interrupt taken by CSR unit
    wire mret_take;           // MRET return taken by CSR unit
    wire [31:0] trap_target;  // Trap handler base (mtvec) or exception return PC (mepc)
    reg  [31:0] idex_pc;

    wire sleep_stall;         // WFI / PMU halt: hold IF/ID, inject bubbles into EX (Dec 2026)
    // Full pipeline stall freezes IF/ID and ID/EX stage advancements
    wire pipeline_stall   = load_use_hazard | mem_busy | stall_for_mul_div | sleep_stall;
    wire stall_idex_exmem = mem_busy | stall_for_mul_div;
    
    // Core clock. Everything below runs on gclk except the WFI/halt controller
    // and the mcycle/minstret counters, which stay on the free-running clk.
    wire gclk;

    // =========================================================================
    // Stage 1: Instruction Fetch (IF Stage)
    // =========================================================================
    reg [31:0] pc; // Architectural Program Counter register
    wire [31:0] pc_next; // next value of pc (drives the I-cache array read address)
    
    // L1 Instruction Cache read data and status signals
    wire [31:0] icache_rdata;
    wire        icache_hit;
    wire        icache_miss;
    wire        icache_idle;
    
    // Instantiate L1 Instruction Cache
    l1_icache #(
        .NUM_SETS(CACHE_SETS),
        .NUM_WAYS(CACHE_WAYS),
        .ID_WIDTH(ID_WIDTH)
    ) u_icache (
        .clk(gclk),
        .rst_n(rst_n),
        .flush(1'b0),
        .cpu_addr(pc),
        .cpu_addr_next(pc_next),
        .cpu_req(!pipeline_stall && !trap_take && !mret_take && !ex_flush),
        .cpu_rdata(icache_rdata),
        .cpu_hit(icache_hit),
        .cpu_miss(icache_miss),
        .idle(icache_idle),
        .M_ARID(M_I_ARID),
        .M_ARADDR(M_I_ARADDR),
        .M_ARLEN(M_I_ARLEN),
        .M_ARSIZE(M_I_ARSIZE),
        .M_ARBURST(M_I_ARBURST),
        .M_ARLOCK(),
        .M_ARCACHE(M_I_ARCACHE),
        .M_ARPROT(M_I_ARPROT),
        .M_ARQOS(M_I_ARQOS),
        .M_ARVALID(M_I_ARVALID),
        .M_ARREADY(M_I_ARREADY),
        .M_RID(M_I_RID),
        .M_RDATA(M_I_RDATA),
        .M_RRESP(M_I_RRESP),
        .M_RLAST(M_I_RLAST),
        .M_RVALID(M_I_RVALID),
        .M_RREADY(M_I_RREADY)
    );

    // Fetch fire condition: cache hit occurs without pipeline stalls or flush requests
    wire if_fire     = icache_hit && !pipeline_stall && !trap_take && !mret_take && !ex_flush;
    wire stall_ifid  = pipeline_stall;
    // Value the pc register takes at the next edge (must mirror the IF/ID always
    // block below exactly): the block-RAM I-cache reads its arrays with it.
    assign pc_next      = (trap_take | mret_take) ? trap_target :
                          ex_flush               ? ex_flush_target :
                          stall_ifid             ? pc :
                          if_fire                ? pc + 32'd4 : pc;

    // Dynamic Branch Predictor signals
    wire        if_pred_taken;
    wire [31:0] if_pred_target;
    wire        if_pred_valid;

    // Branch Predictor training feedback lines from EX stage
    wire        ex_update_en;
    wire [31:0] ex_actual_target;
    wire        ex_actual_taken;
    wire        ex_is_branch;

    // Instantiate Hybrid Branch Predictor
    branch_predictor u_bp (
        .clk(gclk),
        .rst_n(rst_n),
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
    // Next Fetch PC Selection Multiplexer:
    // Priority: Trap/MRET Redirection > EX Mispredict Flush > Dynamic Branch Prediction > Sequential PC+4
    wire [31:0] pc_fetch_next = (trap_take | mret_take) ? trap_target :
                                ex_flush                ? ex_flush_target :
                                ((ENABLE_BRANCH_PREDICTOR && if_pred_valid && if_pred_taken) ?
                                 if_pred_target : pc_plus4);

    // -------------------------------------------------------------------------
    // IF/ID Pipeline Register Storage
    // -------------------------------------------------------------------------
    reg        ifid_valid;
    reg [31:0] ifid_pc, ifid_pc_plus4, ifid_instr;
    
    // Prediction tracking across pipeline stages
    reg        ifid_pred_taken;
    reg [31:0] ifid_pred_target;
    reg        ifid_pred_valid;

    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n) begin
            pc               <= 32'd0;
            ifid_valid       <= 1'b0;
            ifid_pc          <= 32'd0;
            ifid_pc_plus4    <= 32'd0;
            ifid_instr       <= 32'd0;
            ifid_pred_taken  <= 1'b0;
            ifid_pred_target <= 32'd0;
            ifid_pred_valid  <= 1'b0;
        end else if (ex_flush | trap_take | mret_take) begin
            // Trap or branch misprediction: redirect PC and invalidate IF/ID pipeline stage
            pc         <= (trap_take | mret_take) ? trap_target : ex_flush_target;
            ifid_valid <= 1'b0;
        end else if (stall_ifid) begin
            // Pipeline stall: preserve current PC and latch states
        end else if (if_fire) begin
            // Successful instruction fetch: advance PC and register instruction payload
            pc               <= pc + 32'd4;
            ifid_valid       <= 1'b1;
            ifid_pc          <= pc;
            ifid_pc_plus4    <= pc + 32'd4;
            ifid_instr       <= icache_rdata;
            ifid_pred_taken  <= 1'b0;
            ifid_pred_target <= 32'd0;
            ifid_pred_valid  <= 1'b0;
        end else begin
            ifid_valid <= 1'b0;
        end
    end

    // =========================================================================
    // Stage 2: Instruction Decode & Register Read (ID Stage)
    // =========================================================================
    wire [31:0] id_instr = ifid_instr;
    wire [4:0]  id_rd_a  = id_instr[11:7];
    wire [4:0]  id_rs1_a = id_instr[19:15];
    wire [4:0]  id_rs2_a = id_instr[24:20];
    
    // Decoded control signals
    wire id_reg_write, id_mem_write, id_branch, id_jump, id_jump_reg, id_alu_src_b, id_mem_read;
    wire id_uses_rs1, id_uses_rs2, id_mul_div, id_csr_we, id_is_mret, id_is_ecall, id_illegal;
    wire id_npu_start_trigger, id_npu_wait_trigger, id_npu_swap_trigger;
    wire [1:0] id_result_src, id_alu_src_a;
    wire [3:0] id_alu_ctrl;

    // Instantiate Instruction Control Unit
    control_unit u_ctrl (
        .opcode(id_instr[6:0]),
        .funct3(id_instr[14:12]),
        .funct7(id_instr[31:25]),
        .reg_write(id_reg_write),
        .mem_write(id_mem_write),
        .result_src(id_result_src),
        .alu_src_a(id_alu_src_a),
        .alu_src_b(id_alu_src_b),
        .branch(id_branch),
        .jump(id_jump),
        .jump_reg(id_jump_reg),
        .alu_ctrl(id_alu_ctrl),
        .mem_read(id_mem_read),
        .uses_rs1(id_uses_rs1),
        .uses_rs2(id_uses_rs2),
        .mul_div(id_mul_div),
        .csr_we(id_csr_we),
        .is_mret(id_is_mret),
        .is_ecall(id_is_ecall),
        .illegal(id_illegal),
        .npu_start_trigger(id_npu_start_trigger),
        .npu_wait_trigger(id_npu_wait_trigger),
        .npu_swap_trigger(id_npu_swap_trigger)
    );

    // Immediate generation
    wire [31:0] id_rd1, id_rd2, id_imm;
    imm_gen u_imm (
        .instr(id_instr),
        .imm(id_imm)
    );

    // Forward declarations of MEM/WB writeback signals to register file
    reg        memwb_valid;
    reg [31:0] memwb_result;
    reg [4:0]  memwb_rd_a;
    reg        memwb_reg_write;

    // Instantiate 32x32-bit General Purpose Register File
    reg_file u_regs (
        .clk(gclk),
        .we(memwb_reg_write & memwb_valid),
        .ra1(id_rs1_a),
        .ra2(id_rs2_a),
        .wa(memwb_rd_a),
        .wd(memwb_result),
        .rd1(id_rd1),
        .rd2(id_rd2)
    );

    wire id_valid = ifid_valid;

    // -------------------------------------------------------------------------
    // ID/EX Pipeline Register Storage & Hazard Interlocks
    // -------------------------------------------------------------------------
    reg        idex_valid, idex_reg_write, idex_mem_write, idex_branch, idex_jump, idex_jump_reg, idex_alu_src_b;
    reg        idex_npu_start_trigger, idex_npu_swap_trigger, idex_npu_wait_trigger;
    reg [1:0]  idex_alu_src_a, idex_result_src;
    reg [3:0]  idex_alu_ctrl;
    reg [2:0]  idex_funct3;
    reg [4:0]  idex_rs1_a, idex_rs2_a, idex_rd_a;
    reg [31:0] idex_pc_plus4, idex_rd1, idex_rd2, idex_imm;
    reg        idex_mul_div;
    reg        idex_pred_taken, idex_pred_valid;
    reg [31:0] idex_pred_target;
    reg        idex_csr_we, idex_is_mret, idex_is_ecall, idex_illegal;
    reg        idex_is_wfi;
    reg        idex_is_ebreak;
    // WFI = SYSTEM, funct12 0x105, rs1 = rd = 0 (decoded here; control_unit treats it as a NOP)
    wire       id_is_wfi = (id_instr == 32'h1050_0073);
    wire       id_is_ebreak = (id_instr == 32'h0010_0073);   // the decoder treats it as an ECALL; only mcause differs

    // Load-Use Hazard Detection:
    // If the instruction currently in EX stage is a load and its destination register matches
    // an operand read by the instruction in ID stage, insert a 1-cycle bubble pipeline stall.
    wire idex_is_load = idex_valid && (idex_result_src == 2'b01);
    assign load_use_hazard = idex_is_load && (idex_rd_a != 5'd0) &&
                             ((id_uses_rs1 && (idex_rd_a == id_rs1_a)) ||
                              (id_uses_rs2 && (idex_rd_a == id_rs2_a)));

    // Detect if WB stage is committing to a register currently held in ID/EX stage
    wire wb_writing = memwb_valid && memwb_reg_write && (memwb_rd_a != 5'd0);

    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n) begin
            idex_valid             <= 1'b0;
            idex_reg_write         <= 1'b0;
            idex_mem_write         <= 1'b0;
            idex_branch            <= 1'b0;
            idex_jump              <= 1'b0;
            idex_jump_reg          <= 1'b0;
            idex_pc                <= 32'd0;
            idex_pc_plus4          <= 32'd0;
            idex_rd1               <= 32'd0;
            idex_rd2               <= 32'd0;
            idex_imm               <= 32'd0;
            idex_rs1_a             <= 5'd0;
            idex_rs2_a             <= 5'd0;
            idex_rd_a              <= 5'd0;
            idex_funct3            <= 3'd0;
            idex_alu_ctrl          <= 4'd0;
            idex_alu_src_a         <= 2'd0;
            idex_alu_src_b         <= 1'b0;
            idex_result_src        <= 2'd0;
            idex_mul_div           <= 1'b0;
            idex_pred_taken        <= 1'b0;
            idex_pred_valid        <= 1'b0;
            idex_pred_target       <= 32'd0;
            idex_csr_we            <= 1'b0;
            idex_is_mret           <= 1'b0;
            idex_is_ecall          <= 1'b0;
            idex_illegal           <= 1'b0;
            idex_npu_start_trigger <= 1'b0;
            idex_npu_swap_trigger  <= 1'b0;
            idex_npu_wait_trigger  <= 1'b0;
            idex_is_ebreak         <= 1'b0;
            idex_is_wfi            <= 1'b0;
        end else if (!stall_idex_exmem) begin
            // mret_take (fix, 25 Dec 2026): without it the instruction behind MRET, already in ID,
            // entered EX and executed after every trap return (sdk/tests/irq_stress).
            if (ex_flush | load_use_hazard | trap_take | mret_take | sleep_stall) begin
                // Synchronous Bubble Insertion: clear active flags to create a NOP in EX
                idex_valid             <= 1'b0;
                idex_reg_write         <= 1'b0;
                idex_mem_write         <= 1'b0;
                idex_branch            <= 1'b0;
                idex_jump              <= 1'b0;
                idex_mul_div           <= 1'b0;
                idex_csr_we            <= 1'b0;
                idex_is_mret           <= 1'b0;
                idex_is_ecall          <= 1'b0;
                idex_illegal           <= 1'b0;
                idex_npu_start_trigger <= 1'b0;
                idex_npu_swap_trigger  <= 1'b0;
                idex_is_wfi            <= 1'b0;
            end else begin
                // Normal Pipeline Progression: latch decoded fields from ID stage
                idex_valid             <= id_valid;
                idex_pc                <= ifid_pc;
                idex_pc_plus4          <= ifid_pc_plus4;
                idex_rd1               <= id_rd1;
                idex_rd2               <= id_rd2;
                idex_imm               <= id_imm;
                idex_rs1_a             <= id_rs1_a;
                idex_rs2_a             <= id_rs2_a;
                idex_rd_a              <= id_rd_a;
                idex_funct3            <= id_instr[14:12];
                idex_alu_ctrl          <= id_alu_ctrl;
                idex_alu_src_a         <= id_alu_src_a;
                idex_alu_src_b         <= id_alu_src_b;
                idex_result_src        <= id_result_src;
                idex_reg_write         <= id_reg_write & id_valid;
                idex_mem_write         <= id_mem_write & id_valid;
                idex_branch            <= id_branch & id_valid;
                idex_jump              <= id_jump & id_valid;
                idex_jump_reg          <= id_jump_reg;
                idex_mul_div           <= id_mul_div & id_valid;
                idex_pred_taken        <= ifid_pred_taken;
                idex_pred_target       <= ifid_pred_target;
                idex_pred_valid        <= ifid_pred_valid;
                idex_csr_we            <= id_csr_we & id_valid;
                idex_is_mret           <= id_is_mret & id_valid;
                idex_is_ecall          <= id_is_ecall & id_valid;
                idex_illegal           <= (id_illegal | (id_instr[1:0] != 2'b11)) & id_valid;
                idex_npu_start_trigger <= id_npu_start_trigger & id_valid;
                idex_npu_swap_trigger  <= id_npu_swap_trigger & id_valid;
                idex_npu_wait_trigger  <= id_npu_wait_trigger & id_valid;
                idex_is_wfi            <= id_is_wfi & id_valid;
                idex_is_ebreak         <= id_is_ebreak;
            end
        end else begin
            // Pipeline Stalled: If WB stage is writing to a register needed in ID/EX,
            // continuously update the latched register operand so it remains valid when stall clears.
            if (wb_writing && (memwb_rd_a == idex_rs1_a))
                idex_rd1 <= memwb_result;
            if (wb_writing && (memwb_rd_a == idex_rs2_a))
                idex_rd2 <= memwb_result;
        end
    end

    // =========================================================================
    // Stage 3: Execution & Address Generation (EX Stage)
    // =========================================================================
    reg        exmem_valid, exmem_reg_write, exmem_mem_write;
    reg        exmem_npu_start_trigger, exmem_npu_swap_trigger;
    reg [31:0] exmem_exec_result, exmem_store_data, exmem_alu_result_addr;
    reg [31:0] exmem_dma_src, exmem_dma_dst, exmem_dma_cfg;
    reg [4:0]  exmem_rd_a;
    reg [2:0]  exmem_funct3;
    reg [1:0]  exmem_result_src;

    // -------------------------------------------------------------------------
    // Data Forwarding Hazard Unit (RAW Hazard Mitigation)
    // -------------------------------------------------------------------------
    // Detect whether values computed in EX/MEM or MEM/WB stages can be forwarded
    // directly to EX stage ALU inputs, avoiding pipeline stalls.
    wire exmem_is_load = exmem_valid && (exmem_result_src == 2'b01);
    wire exmem_fwd_ok  = exmem_valid && exmem_reg_write && (exmem_rd_a != 5'd0) && !exmem_is_load;
    wire memwb_fwd_ok  = memwb_valid && memwb_reg_write && (memwb_rd_a != 5'd0);

    // Forwarding selectors: 2'b10 = Forward from EX/MEM; 2'b01 = Forward from MEM/WB; 2'b00 = Register File
    wire [1:0] fwd_a = (exmem_fwd_ok && (exmem_rd_a == idex_rs1_a)) ? 2'b10 : 
                       (memwb_fwd_ok && (memwb_rd_a == idex_rs1_a)) ? 2'b01 : 2'b00;
    wire [1:0] fwd_b = (exmem_fwd_ok && (exmem_rd_a == idex_rs2_a)) ? 2'b10 : 
                       (memwb_fwd_ok && (memwb_rd_a == idex_rs2_a)) ? 2'b01 : 2'b00;

    // Operand Multiplexing with Forwarded Data
    wire [31:0] fwd_rs1 = (fwd_a == 2'b10) ? exmem_exec_result : (fwd_a == 2'b01) ? memwb_result : idex_rd1;
    wire [31:0] fwd_rs2 = (fwd_b == 2'b10) ? exmem_exec_result : (fwd_b == 2'b01) ? memwb_result : idex_rd2;

    // ALU Operand Multiplexers
    wire [31:0] ex_alu_a = (idex_alu_src_a == 2'b01) ? idex_pc :
                           (idex_alu_src_a == 2'b10) ? 32'd0   : fwd_rs1;
    wire [31:0] ex_alu_b = idex_alu_src_b ? idex_imm : fwd_rs2;
    wire [31:0] ex_alu_result;
    wire ex_zero, ex_lt, ex_ltu;

    // Instantiate Primary Arithmetic Logic Unit
    alu u_alu (
        .a(ex_alu_a),
        .b(ex_alu_b),
        .alu_ctrl(idex_alu_ctrl),
        .result(ex_alu_result),
        .zero(ex_zero),
        .lt(ex_lt),
        .ltu(ex_ltu)
    );

    // Branch condition resolution based on funct3 relational code
    reg ex_branch_taken_final;
    always @(*) begin
        case (idex_funct3)
            3'b000:  ex_branch_taken_final = ex_zero;   // BEQ
            3'b001:  ex_branch_taken_final = ~ex_zero;  // BNE
            3'b100:  ex_branch_taken_final = ex_lt;     // BLT
            3'b101:  ex_branch_taken_final = ~ex_lt;    // BGE
            3'b110:  ex_branch_taken_final = ex_ltu;    // BLTU
            3'b111:  ex_branch_taken_final = ~ex_ltu;   // BGEU
            default: ex_branch_taken_final = 1'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Branch Predictor Validation & Mispredict Flush Logic
    // -------------------------------------------------------------------------
    assign ex_is_branch      = idex_valid && (idex_jump || idex_branch);
    assign ex_actual_taken   = idex_jump || (idex_branch && ex_branch_taken_final);
    assign ex_actual_target  = idex_jump_reg ? ((fwd_rs1 + idex_imm) & ~32'd1) : (idex_pc + idex_imm);

    wire ex_pred_taken   = ENABLE_BRANCH_PREDICTOR && idex_pred_valid && idex_pred_taken;
    wire ex_mispredict   = ex_is_branch && ((ex_pred_taken != ex_actual_taken) ||
                                            (ex_actual_taken && (idex_pred_target != ex_actual_target)));
    
    // Assert pipeline flush when branch resolution contradicts earlier speculative prediction
    // npu.wait (reworked 25 Dec 2026): while a DMA transfer runs the instruction jumps to itself. It used to
    // stall in ID until the DMA interrupt line rose: no other interrupt was taken, and it hung for ever when no
    // transfer was running or when the last one had been started without IRQ_EN (libnrv does that).
    // npu_start_pulse covers an npu.start directly in front, which the DMA shows one cycle later.
    // Test: sim/soc_directed (npu_wait).
    wire npu_wait_retry    = idex_valid && idex_npu_wait_trigger && (dma_busy || npu_start_pulse);
    assign ex_flush        = idex_valid && !stall_idex_exmem && (ex_mispredict || npu_wait_retry) && !trap_take;
    assign ex_flush_target = npu_wait_retry ? idex_pc : ex_actual_taken ? ex_actual_target : idex_pc_plus4;
    assign ex_update_en    = ENABLE_BRANCH_PREDICTOR && idex_valid && !stall_idex_exmem && ex_is_branch && !trap_take;

    // -------------------------------------------------------------------------
    // RV32M Hardware Multiplier / Divider Unit Integration
    // -------------------------------------------------------------------------
    wire        mul_div_done, mul_div_busy;
    wire [31:0] mul_div_result;

    reg mul_div_done_latched;
    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n)
            mul_div_done_latched <= 1'b0;
        else if (!stall_idex_exmem)
            mul_div_done_latched <= 1'b0;
        else if (mul_div_done)
            mul_div_done_latched <= 1'b1;
    end

    wire mul_div_ready     = mul_div_done || mul_div_done_latched;
    wire mul_div_start     = idex_valid && idex_mul_div && !mul_div_busy && !mul_div_ready;
    assign stall_for_mul_div = idex_valid && idex_mul_div && !mul_div_ready;

    mul_div_unit u_muldiv (
        .clk(gclk),
        .rst_n(rst_n),
        .start(mul_div_start),
        .op(idex_funct3),
        .a(fwd_rs1),
        .b(fwd_rs2),
        .result(mul_div_result),
        .done(mul_div_done),
        .busy(mul_div_busy)
    );

    // -------------------------------------------------------------------------
    // Machine Mode CSR Subsystem Integration
    // -------------------------------------------------------------------------
    wire [31:0] csr_rdata;
    wire        wake_pending;     // |(mip & mie) from the CSR unit (WFI wake-up)
    wire [31:0] csr_wdata_in = idex_funct3[2] ? {27'd0, idex_rs1_a} : fwd_rs1;
    // Synchronous exceptions: ECALL from M-mode = 11, illegal instruction = 2 (added Dec 2026)
    wire [3:0]  ex_cause     = idex_illegal ? 4'd2 : !idex_is_ecall ? 4'd0 : idex_is_ebreak ? 4'd3 : 4'd11;

    csr #(.HART_ID(HART_ID)) u_csr (
        .clk(gclk),
        .rst_n(rst_n),
        .csr_addr(idex_imm[11:0]),
        .csr_we(idex_csr_we && !stall_idex_exmem),
        .csr_op(idex_funct3[1:0]),
        .csr_wdata(csr_wdata_in),
        .csr_rdata(csr_rdata),
        .commit_pc(idex_pc),
        .is_exception((idex_is_ecall | idex_illegal) && idex_valid && !stall_idex_exmem),
        .ex_cause(ex_cause),
        .mret_exec(idex_is_mret && idex_valid && !stall_idex_exmem),
        .ext_irq(ext_irq),
        .tmr_irq(tmr_irq),
        .irq_window(idex_valid & ~stall_idex_exmem),   // precise interrupts (see csr.v)
        .cycle_count(perf_cycle),
        .instr_count(perf_instr),
        .trap_take(trap_take),
        .mret_take(mret_take),
        .trap_target(trap_target),
        .wake_pending(wake_pending)
    );

    // -------------------------------------------------------------------------
    // EX/MEM Pipeline Register Storage
    // -------------------------------------------------------------------------
    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n) begin
            exmem_valid             <= 1'b0;
            exmem_reg_write         <= 1'b0;
            exmem_mem_write         <= 1'b0;
            exmem_exec_result       <= 32'd0;
            exmem_store_data        <= 32'd0;
            exmem_alu_result_addr   <= 32'd0;
            exmem_rd_a              <= 5'd0;
            exmem_funct3            <= 3'd0;
            exmem_result_src        <= 2'd0;
            exmem_npu_start_trigger <= 1'b0;
            exmem_npu_swap_trigger  <= 1'b0;
            exmem_dma_src           <= 32'd0;
            exmem_dma_dst           <= 32'd0;
            exmem_dma_cfg           <= 32'd0;
        end else if (!stall_idex_exmem) begin
            exmem_valid             <= idex_valid && !trap_take && !npu_wait_retry;   // MRET writes nothing, but it retires (minstret)
            exmem_exec_result       <= idex_csr_we ? csr_rdata :
                                       idex_mul_div ? mul_div_result :
                                       (idex_result_src == 2'b10) ? idex_pc_plus4 : ex_alu_result;
            exmem_store_data        <= fwd_rs2;
            exmem_alu_result_addr   <= ex_alu_result;
            exmem_rd_a              <= idex_rd_a;
            exmem_funct3            <= idex_funct3;
            exmem_reg_write         <= idex_reg_write;
            exmem_mem_write         <= idex_mem_write;
            exmem_result_src        <= idex_result_src;
            exmem_npu_start_trigger <= idex_npu_start_trigger && !trap_take && !mret_take;
            exmem_npu_swap_trigger  <= idex_npu_swap_trigger && !trap_take && !mret_take;
            exmem_dma_src           <= fwd_rs1;
            exmem_dma_dst           <= fwd_rs2;
            exmem_dma_cfg           <= idex_imm;
        end
    end

    // =========================================================================
    // Stage 4: Memory Access & L1 D-Cache Interface (MEM Stage)
    // =========================================================================
    // FIX (25 Dec 2026): while a DIV/REM (or MUL) holds EX, EX/MEM keeps the older instruction so that its
    // result can still be forwarded. That instruction used to be executed again and again: a store or load was
    // repeated on the bus, npu.start started several transfers, minstret over-counted. exmem_retired marks an
    // instruction that has already left for WB; it stays visible to forwarding only.
    // Test: sim/soc_directed (access_div, minstret).
    reg  exmem_retired;
    wire exmem_live      = exmem_valid && !exmem_retired;
    wire exmem_needs_mem = exmem_live && (exmem_mem_write || exmem_is_load);
    reg  mem_txn_started;
    
    wire mem_we = exmem_live && exmem_mem_write && !mem_txn_started;
    wire mem_re = exmem_live && exmem_is_load && !mem_txn_started;
    wire [31:0] mem_rdata_w;
    wire mem_done_w;

    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n)
            mem_txn_started <= 1'b0;
        else if (mem_done_w)
            mem_txn_started <= 1'b0;
        else if (mem_we || mem_re)
            mem_txn_started <= 1'b1;
    end

    wire exmem_leaves = exmem_live && (!exmem_needs_mem || mem_done_w);   // goes to MEM/WB at the next edge
    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n)
            exmem_retired <= 1'b0;
        else if (!stall_idex_exmem)
            exmem_retired <= 1'b0;                                        // EX/MEM takes the next instruction
        else if (exmem_leaves)
            exmem_retired <= 1'b1;
    end

    // Memory bus stall condition asserted while transaction is pending
    assign mem_busy = exmem_needs_mem && !mem_done_w && (mem_txn_started || mem_we || mem_re);

    // -------------------------------------------------------------------------
    // Store Data Alignment & Byte Strobe Logic
    // -------------------------------------------------------------------------
    wire [31:0] mem_wdata_aligned = 
        (exmem_funct3[1:0] == 2'b00) ? {4{exmem_store_data[7:0]}}  : // Byte (SB)
        (exmem_funct3[1:0] == 2'b01) ? {2{exmem_store_data[15:0]}} : // Halfword (SH)
                                       exmem_store_data;              // Word (SW)
                                       
    wire [3:0] mem_wstrb = 
        (exmem_funct3[1:0] == 2'b00) ? (4'b0001 << exmem_alu_result_addr[1:0]) :
        (exmem_funct3[1:0] == 2'b01) ? (exmem_alu_result_addr[1] ? 4'b1100 : 4'b0011) :
                                       4'b1111;

    wire cache_hit, cache_miss;
    wire dcache_idle;
    // Instantiate L1 Data Cache with MMIO Bypass
    l1_dcache #(
        .NUM_SETS(CACHE_SETS),   // FIX (Dec 2026): was hard-coded 16, CACHE_SETS only sized the I-cache
        .WORDS_PER_LINE(4),
        .NUM_WAYS(2),
        .ID_WIDTH(ID_WIDTH)
    ) u_dcache (
        .clk(gclk),
        .rst_n(rst_n),
        .flush(1'b0),
        .cpu_addr(exmem_alu_result_addr),
        // next MEM-stage address (mirrors the EX/MEM register update): lets the
        // block-RAM D-cache read its arrays one cycle early
        .cpu_addr_next(stall_idex_exmem ? exmem_alu_result_addr : ex_alu_result),
        .cpu_wdata(mem_wdata_aligned),
        .cpu_wstrb(mem_wstrb),
        .cpu_we(mem_we),
        .cpu_re(mem_re),
        .cpu_rdata(mem_rdata_w),
        .cpu_done(mem_done_w),
        .cpu_hit(cache_hit),
        .cpu_miss(cache_miss),
        .idle(dcache_idle),
        
        // AXI4 Write Channels
        .M_AWID(),
        .M_AWADDR(M_D_AWADDR),
        .M_AWLEN(M_D_AWLEN),
        .M_AWSIZE(M_D_AWSIZE),
        .M_AWBURST(M_D_AWBURST),
        .M_AWLOCK(),
        .M_AWCACHE(),
        .M_AWPROT(),
        .M_AWQOS(),
        .M_AWVALID(M_D_AWVALID),
        .M_AWREADY(M_D_AWREADY),
        .M_WDATA(M_D_WDATA),
        .M_WSTRB(M_D_WSTRB),
        .M_WLAST(M_D_WLAST),
        .M_WVALID(M_D_WVALID),
        .M_WREADY(M_D_WREADY),
        .M_BID(M_D_BID),
        .M_BRESP(M_D_BRESP),
        .M_BVALID(M_D_BVALID),
        .M_BREADY(M_D_BREADY),

        // AXI4 Read Channels
        .M_ARID(),
        .M_ARADDR(M_D_ARADDR),
        .M_ARLEN(M_D_ARLEN),
        .M_ARSIZE(M_D_ARSIZE),
        .M_ARBURST(M_D_ARBURST),
        .M_ARLOCK(),
        .M_ARCACHE(),
        .M_ARPROT(),
        .M_ARQOS(),
        .M_ARVALID(M_D_ARVALID),
        .M_ARREADY(M_D_ARREADY),
        .M_RID({ID_WIDTH{1'b0}}),
        .M_RDATA(M_D_RDATA),
        .M_RRESP(M_D_RRESP),
        .M_RLAST(M_D_RLAST),
        .M_RVALID(M_D_RVALID),
        .M_RREADY(M_D_RREADY)
    );

    // -------------------------------------------------------------------------
    // Load Data Shifting and Sign/Zero Extension Logic
    // -------------------------------------------------------------------------
    wire [1:0]  load_byte_off = exmem_alu_result_addr[1:0];
    wire [31:0] load_shifted  = mem_rdata_w >> (load_byte_off * 8);
    wire [7:0]  load_byte     = load_shifted[7:0];
    wire [15:0] load_half     = exmem_alu_result_addr[1] ? mem_rdata_w[31:16] : mem_rdata_w[15:0];

    wire [31:0] load_result = 
        (exmem_funct3 == 3'b000) ? {{24{load_byte[7]}}, load_byte}   : // LB  (Signed Byte)
        (exmem_funct3 == 3'b001) ? {{16{load_half[15]}}, load_half}  : // LH  (Signed Halfword)
        (exmem_funct3 == 3'b010) ? mem_rdata_w                       : // LW  (Word)
        (exmem_funct3 == 3'b100) ? {24'd0, load_byte}                : // LBU (Unsigned Byte)
        (exmem_funct3 == 3'b101) ? {16'd0, load_half}                : // LHU (Unsigned Halfword)
                                   mem_rdata_w;

    // =========================================================================
    // Stage 5: Write-Back & Performance Profiling (WB Stage)
    // =========================================================================
    always @(posedge gclk or negedge rst_n) begin
        if (!rst_n) begin
            memwb_valid     <= 1'b0;
            memwb_result    <= 32'd0;
            memwb_rd_a      <= 5'd0;
            memwb_reg_write <= 1'b0;
        end else if (exmem_leaves) begin
            memwb_valid     <= 1'b1;
            memwb_result    <= exmem_is_load ? load_result : exmem_exec_result;
            memwb_rd_a      <= exmem_rd_a;
            memwb_reg_write <= exmem_reg_write;
        end else begin
            memwb_valid     <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // 64-Bit Performance Instrumentation Registers (Cycle & Instruction Counters)
    // -------------------------------------------------------------------------
    // (perf_cycle / perf_instr are declared near the top of the module because
    //  the CSR unit reads them as mcycle / minstret.)
    always @(posedge clk or negedge rst_n) begin   // free-running: mcycle counts sleep too
        if (!rst_n) begin
            perf_cycle <= 64'd0;
            perf_instr <= 64'd0;
        end else begin
            perf_cycle <= perf_cycle + 64'd1;
            if (memwb_valid) begin
                perf_instr <= perf_instr + 64'd1;
            end
        end
    end
    
    assign cycle_count = perf_cycle;
    assign instr_count = perf_instr;


    // =========================================================================
    // Low power: WFI sleep, PMU halt and core clock gating (Dec 2026)
    // =========================================================================
    // * WFI in EX (valid, not trapped, no enabled interrupt pending) holds the
    //   next instruction in IF/ID and injects bubbles (sleep_stall); the
    //   instruction retires as a NOP. If an enabled interrupt is already
    //   pending (|(mip & mie)) WFI is a plain NOP; if it is pending AND
    //   mstatus.MIE = 1 the interrupt is taken on WFI itself (mepc = WFI,
    //   WFI re-executes after mret: the usual "interrupt before WFI" case).
    // * sleep_q (free clock) is set when WFI leaves EX and cleared by
    //   wake_pending. On wake the held instruction (WFI + 4) enters EX, where
    //   the interrupt is taken precisely (mepc = WFI + 4) when MIE = 1, or it
    //   simply continues when MIE = 0.
    // * halt_req (PMU CLK_EN bit for this core) parks the hart the same way.
    // * Once parked AND drained (no MEM/WB instruction, caches idle, no mul/div)
    //   the core clock enable drops: `NRV_ASIC -> ICG cell on gclk;
    //   FPGA -> gclk = clk and the stall itself is the clock enable (no gated
    //   clock in the FPGA fabric). clk_gated reports the enable for the PMU.
    reg  sleep_q;
    wire wfi_in_ex   = idex_valid & idex_is_wfi;
    assign sleep_stall = sleep_q | halt_req | (wfi_in_ex & ~wake_pending);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            sleep_q <= 1'b0;
        else if (wake_pending)
            sleep_q <= 1'b0;
        else if (wfi_in_ex & ~stall_idex_exmem & ~trap_take)
            sleep_q <= 1'b1;
    end

    wire core_quiet  = ~exmem_valid & ~memwb_valid & ~mem_txn_started & ~mul_div_busy &
                       icache_idle & dcache_idle & ~idex_valid;
    wire core_clk_en = ~(((sleep_q & ~wake_pending) | halt_req) & core_quiet);
    assign sleeping  = sleep_q | halt_req;
    assign clk_gated = ~core_clk_en;

`ifdef NRV_ASIC
    // Glitch-free latch + AND clock gate (replace by the library ICG cell)
    reg core_clk_en_l;
    /* verilator lint_off LATCH */
    /* verilator lint_off COMBDLY */
    always @(clk or core_clk_en) if (!clk) core_clk_en_l <= core_clk_en;
    /* verilator lint_on COMBDLY */
    /* verilator lint_on LATCH */
    assign gclk = clk & core_clk_en_l;
`else
    assign gclk = clk;
`endif

    // =========================================================================
    // Custom Coprocessor Trigger Signals (NPU Hardware Acceleration)
    // =========================================================================
    assign npu_start_pulse = exmem_live & exmem_npu_start_trigger;
    assign npu_swap_pulse  = exmem_live & exmem_npu_swap_trigger;
    assign custom_dma_src  = exmem_dma_src;
    assign custom_dma_dst  = exmem_dma_dst;
    assign custom_dma_cfg  = exmem_dma_cfg;

endmodule
