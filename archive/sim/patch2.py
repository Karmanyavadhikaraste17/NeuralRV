import re

with open('../rtl/cpu_core_pipeline.v', 'r') as f:
    text = f.read()

# 1. Replace the AXI Fetch Handshake
old_handshake = '''    // cache front end could leave fall-through instructions in flight across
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
    assign M_I_RREADY  = if_pending && !pipeline_stall;'''

new_handshake = '''    wire [31:0] icache_rdata;
    wire icache_hit, icache_miss;
    
    l1_icache #(.ID_WIDTH(ID_WIDTH)) u_icache (
        .clk(clk), .rst_n(rst_n), .flush(ex_flush || trap_take || mret_take),
        .cpu_addr(pc),
        .cpu_req(!pipeline_stall && !trap_take && !mret_take && !ex_flush),
        .cpu_rdata(icache_rdata),
        .cpu_hit(icache_hit),
        .cpu_miss(icache_miss),
        .M_ARID(M_I_ARID), .M_ARADDR(M_I_ARADDR), .M_ARLEN(M_I_ARLEN),
        .M_ARSIZE(M_I_ARSIZE), .M_ARBURST(M_I_ARBURST), .M_ARLOCK(),
        .M_ARCACHE(M_I_ARCACHE), .M_ARPROT(M_I_ARPROT), .M_ARQOS(M_I_ARQOS),
        .M_ARVALID(M_I_ARVALID), .M_ARREADY(M_I_ARREADY),
        .M_RID(M_I_RID), .M_RDATA(M_I_RDATA), .M_RRESP(M_I_RRESP),
        .M_RLAST(M_I_RLAST), .M_RVALID(M_I_RVALID), .M_RREADY(M_I_RREADY)
    );

    wire if_fire = icache_hit && !pipeline_stall && !trap_take && !mret_take && !ex_flush;
    wire stall_ifid = pipeline_stall;'''

text = text.replace(old_handshake, new_handshake)

# 2. Remove ar_pc_reg and if_pending declarations
text = re.sub(r'reg \[31:0\] ar_pc_reg;\n', '', text)
text = re.sub(r'reg if_pending;\n', '', text)
text = re.sub(r'reg discard_inflight;\n', '', text)

# 3. Replace the always block for PC
old_always = '''    always @(posedge clk or negedge rst_n) begin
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
    end'''

new_always = '''    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc <= 32'd0;
            ifid_valid <= 1'b0;
            ifid_pc <= 32'd0;
            ifid_pc_plus4 <= 32'd0;
            ifid_instr <= 32'd0;
            ifid_pred_taken <= 1'b0;
            ifid_pred_target <= 32'd0;
            ifid_pred_valid <= 1'b0;
        end else if (ex_flush | trap_take | mret_take) begin
            pc <= (trap_take | mret_take) ? trap_target : ex_flush_target;
            ifid_valid <= 1'b0;
        end else if (stall_ifid) begin
            // Hold PC and pipeline registers on stall
        end else if (if_fire) begin
            pc <= pc + 32'd4;
            ifid_valid <= 1'b1;
            ifid_pc <= pc;
            ifid_pc_plus4 <= pc + 32'd4;
            ifid_instr <= icache_rdata;
            ifid_pred_taken <= 1'b0;
            ifid_pred_target <= 32'd0;
            ifid_pred_valid <= 1'b0;
        end else begin
            ifid_valid <= 1'b0;
        end
    end'''

text = text.replace(old_always, new_always)

with open('../rtl/cpu_core_pipeline.v', 'w') as f:
    f.write(text)
