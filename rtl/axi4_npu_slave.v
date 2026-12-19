// =============================================================================
// Module Name:   axi4_npu_slave
// Subsystem:     Neural Processing Unit (NPU) / Acceleration Subsystem
// Architecture:  AXI4 slave: 2 KB ping-pong SRAM + command queue + one
//                npu_systolic_array (NxN INT8 GEMV engine)
//
// REWRITTEN Dec 2026 (see docs/RTL_FIXES.md). The previous control logic had
// several functional bugs that the uniform-data testbench could not expose:
//   1. Command-queue fields were packed {stream,act[1:0],bias,buf} but decoded
//      as bias=bit0, act=bits[2:1], stream=bit3 -> ReLU/bias came out wrong.
//   2. The CTRL BUF_SEL bit (soc.h NPU_CTRL_BUF_SEL, bit 1) was ignored; the
//      engine alternated buffers on its own, so repeated launches on buffer A
//      computed on stale buffer B data.
//   3. The load FSM filled the array instance of the *other* buffer while the
//      compute FSM ran (and cleared) the current one.
//   4. Weight rows were loaded 0..N-1 into a shift-down register, so output
//      row r used RAM row N-1-r.
//   5. 'cmd_enable_sparsity' was an undeclared (implicit, undriven) net.
//   6. AXI bursts were not supported (one B response per beat, AWLEN ignored).
// The new engine processes queued commands strictly in order with a single
// array instance (half the multipliers of the old two-instance design).
// Load/compute overlap across commands is NOT implemented (future work); the
// ping-pong benefit today is that the CPU/DMA can fill one SRAM buffer while
// the engine works on the other.
//
// Register / memory map (byte offsets inside the 4 KB slave window):
//   0x000-0x3FF  Buffer A   (word 0x000-0x0FF of npu_local_ram)
//   0x400-0x7FF  Buffer B   (word 0x100-0x1FF)
//     inside a buffer, for N=4 / INT8 (1 word per row):
//       +0x00..+0x0C  W row 0..3   (byte c of the word = W[row][c], signed)
//       +0x10         activation x (byte c = x[c], signed)
//       +0x14..+0x20  bias[0..3]   (INT32)
//       +0x24..+0x30  out[0..3]    (INT32, written by the engine)
//   0x800  CTRL   W: bit0 START (enqueue), bit1 BUF_SEL (0=A,1=B), bit2 EN_BIAS,
//                    bits[4:3] ACT (00 none, 01 ReLU, 10 leaky, 11 >>>2),
//                    bit6 STREAM_ACT (accepted, no effect), bit7 reserved.
//                 R: last value written with bit0 = 0.
//   0x804  STATUS R: bit0 BUSY (queue non-empty), bit1 QUEUE_FULL,
//                    bits[4:2] queue count, bit5 engine loading, bit6 engine
//                    computing, bit7 OVERFLOW (START while full; W1C).
//   0x810/0x814  cycles spent in COMPUTE (64-bit)
//   0x818/0x81C  cycles spent loading operands from SRAM (64-bit)
//   0x820        number of completed commands (32-bit)
// Writes are full-word only (WSTRB ignored). INCR bursts supported.
// irq: one-cycle pulse per completed command.
//
// Parameters: ARRAY_SIZE (4), DATA_WIDTH (8), ACCUM_WIDTH (32, must be 32),
//             ID_WIDTH (4), CMD_QUEUE_DEPTH (4, power of two)
// =============================================================================

`timescale 1ns / 1ps

module axi4_npu_slave #(
    parameter ARRAY_SIZE      = 4,
    parameter DATA_WIDTH      = 8,
    parameter ACCUM_WIDTH     = 32,
    parameter ID_WIDTH        = 4,
    parameter CMD_QUEUE_DEPTH = 4
) (
    input  wire                   clk,
    input  wire                   rst_n,

    input  wire [ID_WIDTH-1:0]    S_AWID,
    input  wire [31:0]            S_AWADDR,
    input  wire [7:0]             S_AWLEN,
    input  wire [2:0]             S_AWSIZE,
    input  wire [1:0]             S_AWBURST,
    input  wire                   S_AWLOCK,
    input  wire [3:0]             S_AWCACHE,
    input  wire [2:0]             S_AWPROT,
    input  wire [3:0]             S_AWQOS,
    input  wire                   S_AWVALID,
    output wire                   S_AWREADY,

    input  wire [31:0]            S_WDATA,
    input  wire [3:0]             S_WSTRB,
    input  wire                   S_WLAST,
    input  wire                   S_WVALID,
    output wire                   S_WREADY,

    output reg  [ID_WIDTH-1:0]    S_BID,
    output wire [1:0]             S_BRESP,
    output reg                    S_BVALID,
    input  wire                   S_BREADY,

    input  wire [ID_WIDTH-1:0]    S_ARID,
    input  wire [31:0]            S_ARADDR,
    input  wire [7:0]             S_ARLEN,
    input  wire [2:0]             S_ARSIZE,
    input  wire [1:0]             S_ARBURST,
    input  wire                   S_ARLOCK,
    input  wire [3:0]             S_ARCACHE,
    input  wire [2:0]             S_ARPROT,
    input  wire [3:0]             S_ARQOS,
    input  wire                   S_ARVALID,
    output wire                   S_ARREADY,

    output reg  [ID_WIDTH-1:0]    S_RID,
    output reg  [31:0]            S_RDATA,
    output wire [1:0]             S_RRESP,
    output reg                    S_RLAST,
    output reg                    S_RVALID,
    input  wire                   S_RREADY,

    output reg                    irq
);

    // ------------------------------------------------------------------------
    // Layout
    // ------------------------------------------------------------------------
    localparam ROW_WIDTH     = ARRAY_SIZE * DATA_WIDTH;
    localparam WORDS_PER_ROW = (ROW_WIDTH + 31) / 32;
    localparam OFF_W    = 0;
    localparam OFF_ACT  = ARRAY_SIZE * WORDS_PER_ROW;
    localparam OFF_BIAS = OFF_ACT + WORDS_PER_ROW;
    localparam OFF_OUT  = OFF_BIAS + ARRAY_SIZE;
    localparam QP_W     = (CMD_QUEUE_DEPTH > 1) ? $clog2(CMD_QUEUE_DEPTH) : 1;
    localparam CNT_W    = $clog2(CMD_QUEUE_DEPTH + 1);
    localparam IDX_W    = 8;

    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;

    // ------------------------------------------------------------------------
    // Local dual-port RAM: port A = AXI, port B = engine
    // ------------------------------------------------------------------------
    reg         ram_ena_A, ram_we_A;
    reg  [8:0]  ram_addr_A;
    reg  [31:0] ram_din_A;
    wire [31:0] ram_dout_A;
    reg         ram_ena_B, ram_we_B;
    reg  [8:0]  ram_addr_B;
    reg  [31:0] ram_din_B;
    wire [31:0] ram_dout_B;

    npu_local_ram u_ram (
        .clk(clk),
        .ena_A(ram_ena_A), .we_A(ram_we_A), .addr_A(ram_addr_A), .din_A(ram_din_A), .dout_A(ram_dout_A),
        .ena_B(ram_ena_B), .we_B(ram_we_B), .addr_B(ram_addr_B), .din_B(ram_din_B), .dout_B(ram_dout_B)
    );

    // ------------------------------------------------------------------------
    // Control / status registers and command queue
    // ------------------------------------------------------------------------
    reg [31:0] ctrl_shadow;
    reg [63:0] perf_cycles_active;
    reg [63:0] perf_cycles_loading;
    reg [31:0] perf_cmds_done;
    reg        overflow;

    reg [3:0]       cmd_queue [0:CMD_QUEUE_DEPTH-1]; // {act[1:0], en_bias, buf_sel}
    reg [QP_W-1:0]  cmd_wr_ptr, cmd_rd_ptr;
    reg [CNT_W-1:0] cmd_count;
    wire cmd_full  = (cmd_count == CMD_QUEUE_DEPTH);
    wire cmd_empty = (cmd_count == 0);

    reg  cmd_push;          // from AXI write path
    reg  [3:0] cmd_push_val;
    reg  cmd_pop;           // from engine

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cmd_wr_ptr <= {QP_W{1'b0}};
            cmd_rd_ptr <= {QP_W{1'b0}};
            cmd_count  <= {CNT_W{1'b0}};
        end else begin
            if (cmd_push) begin
                cmd_queue[cmd_wr_ptr] <= cmd_push_val;
                cmd_wr_ptr <= cmd_wr_ptr + 1'b1;
            end
            if (cmd_pop)
                cmd_rd_ptr <= cmd_rd_ptr + 1'b1;
            case ({cmd_push, cmd_pop})
                2'b10:   cmd_count <= cmd_count + 1'b1;
                2'b01:   cmd_count <= cmd_count - 1'b1;
                default: ;
            endcase
        end
    end

    // Engine state (declared early: used in STATUS)
    localparam E_IDLE = 4'd0, E_W_REQ = 4'd1, E_W_CAP = 4'd2, E_W_SHIFT = 4'd3,
               E_A_REQ = 4'd4, E_A_CAP = 4'd5, E_B_REQ = 4'd6, E_B_CAP = 4'd7,
               E_COMPUTE = 4'd8, E_WRITE = 4'd9, E_DONE = 4'd10;
    reg [3:0] e_state;
    wire e_loading   = (e_state >= E_W_REQ) && (e_state <= E_B_CAP);
    wire e_computing = (e_state == E_COMPUTE);

    wire [2:0]  cnt3 = cmd_count;   // zero-extended / truncated to the 3-bit field
    wire [31:0] status_word = {24'd0, overflow, e_computing, e_loading, cnt3,
                               cmd_full, !cmd_empty};

    // ------------------------------------------------------------------------
    // AXI write path (INCR bursts, full-word writes)
    // ------------------------------------------------------------------------
    reg        w_busy;
    reg [11:0] w_addr;
    reg [1:0]  w_burst;
    localparam R_IDLE = 2'd0, R_ISSUE = 2'd1, R_CAP = 2'd2, R_DATA = 2'd3;
    reg [1:0]  r_state;

    assign S_AWREADY = !w_busy && !S_BVALID;
    // Port A is shared with the read path: no write beat in the read-issue cycle
    assign S_WREADY  = w_busy && (r_state != R_ISSUE);
    wire   w_beat    = S_WVALID && S_WREADY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_busy <= 1'b0; w_addr <= 12'd0; w_burst <= 2'b01;
            S_BVALID <= 1'b0; S_BID <= {ID_WIDTH{1'b0}};
            ctrl_shadow <= 32'd0; overflow <= 1'b0;
        end else begin
            if (S_AWVALID && S_AWREADY) begin
                w_busy  <= 1'b1;
                w_addr  <= S_AWADDR[11:0];
                w_burst <= S_AWBURST;
                S_BID   <= S_AWID;
            end
            if (w_beat) begin
                if (w_addr == 12'h800)
                    ctrl_shadow <= {S_WDATA[31:1], 1'b0};
                if (w_addr == 12'h804 && S_WDATA[7])
                    overflow <= 1'b0;
                if (w_addr == 12'h800 && S_WDATA[0] && cmd_full)
                    overflow <= 1'b1;
                if (w_burst != 2'b00) w_addr <= w_addr + 12'd4;
                if (S_WLAST) begin
                    w_busy   <= 1'b0;
                    S_BVALID <= 1'b1;
                end
            end
            if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;
        end
    end

    always @(*) begin
        cmd_push     = w_beat && (w_addr == 12'h800) && S_WDATA[0] && !cmd_full;
        cmd_push_val = {S_WDATA[4:3], S_WDATA[2], S_WDATA[1]};
    end

    // ------------------------------------------------------------------------
    // AXI read path (INCR bursts): ISSUE (RAM addr) -> CAP (RDATA) -> DATA
    // ------------------------------------------------------------------------
    reg [11:0] r_addr;
    reg [1:0]  r_burst;
    reg [7:0]  r_left;
    assign S_ARREADY = (r_state == R_IDLE);

    reg [31:0] csr_rdata;
    always @(*) begin
        case (r_addr)
            12'h800: csr_rdata = ctrl_shadow;
            12'h804: csr_rdata = status_word;
            12'h810: csr_rdata = perf_cycles_active[31:0];
            12'h814: csr_rdata = perf_cycles_active[63:32];
            12'h818: csr_rdata = perf_cycles_loading[31:0];
            12'h81C: csr_rdata = perf_cycles_loading[63:32];
            12'h820: csr_rdata = perf_cmds_done;
            default: csr_rdata = 32'd0;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state <= R_IDLE; r_addr <= 12'd0; r_burst <= 2'b01; r_left <= 8'd0;
            S_RVALID <= 1'b0; S_RLAST <= 1'b0; S_RDATA <= 32'd0; S_RID <= {ID_WIDTH{1'b0}};
        end else begin
            case (r_state)
                R_IDLE: if (S_ARVALID) begin
                    r_addr  <= S_ARADDR[11:0];
                    r_burst <= S_ARBURST;
                    r_left  <= S_ARLEN;
                    S_RID   <= S_ARID;
                    r_state <= R_ISSUE;
                end
                R_ISSUE: r_state <= R_CAP;   // RAM read issued this cycle
                R_CAP: begin
                    S_RDATA  <= r_addr[11] ? csr_rdata : ram_dout_A;
                    S_RVALID <= 1'b1;
                    S_RLAST  <= (r_left == 8'd0);
                    r_state  <= R_DATA;
                end
                R_DATA: if (S_RREADY) begin
                    S_RVALID <= 1'b0;
                    S_RLAST  <= 1'b0;
                    if (r_left == 8'd0) r_state <= R_IDLE;
                    else begin
                        r_left  <= r_left - 8'd1;
                        if (r_burst != 2'b00) r_addr <= r_addr + 12'd4;
                        r_state <= R_ISSUE;
                    end
                end
            endcase
        end
    end

    // Port A mux: write beats have the port except in R_ISSUE (WREADY gated)
    always @(*) begin
        ram_ena_A  = 1'b0;
        ram_we_A   = 1'b0;
        ram_addr_A = r_addr[10:2];
        ram_din_A  = S_WDATA;
        if (w_beat && !w_addr[11]) begin
            ram_ena_A  = 1'b1;
            ram_we_A   = 1'b1;
            ram_addr_A = w_addr[10:2];
        end else if (r_state == R_ISSUE && !r_addr[11]) begin
            ram_ena_A  = 1'b1;
        end
    end

    // ------------------------------------------------------------------------
    // Compute engine
    // ------------------------------------------------------------------------
    reg  [3:0]                          cur_cmd;
    wire                                cur_buf  = cur_cmd[0];
    wire                                cur_bias = cur_cmd[1];
    wire [1:0]                          cur_act  = cur_cmd[3:2];
    wire [8:0]                          buf_base = cur_buf ? 9'h100 : 9'h000;

    reg  [IDX_W-1:0]                    item;      // row / element index
    reg  [IDX_W-1:0]                    word;      // word within a row
    reg  [ROW_WIDTH-1:0]                row_buf;   // assembled row
    reg  [ROW_WIDTH-1:0]                act_reg;
    reg  [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] bias_reg;
    reg  [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] out_reg;
    reg                                 arr_enable, arr_load;
    wire [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] arr_out;
    wire                                arr_valid;

    npu_systolic_array #(
        .ARRAY_SIZE(ARRAY_SIZE), .DATA_WIDTH(DATA_WIDTH), .ACCUM_WIDTH(ACCUM_WIDTH)
    ) u_array (
        .clk(clk), .rst_n(rst_n),
        .enable(arr_enable), .load_weights(arr_load),
        .weight_in(row_buf), .activation_in(act_reg), .bias_in(bias_reg),
        .enable_bias(cur_bias), .activation_type(cur_act), .enable_sparsity(1'b0),
        .accum_out(arr_out), .out_valid(arr_valid)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            e_state <= E_IDLE; cur_cmd <= 4'd0; item <= 0; word <= 0;
            row_buf <= 0; act_reg <= 0; bias_reg <= 0; out_reg <= 0;
            arr_enable <= 1'b0; arr_load <= 1'b0; cmd_pop <= 1'b0; irq <= 1'b0;
            perf_cycles_active <= 64'd0; perf_cycles_loading <= 64'd0; perf_cmds_done <= 32'd0;
        end else begin
            arr_load  <= 1'b0;
            cmd_pop   <= 1'b0;
            irq       <= 1'b0;
            if (e_loading)   perf_cycles_loading <= perf_cycles_loading + 64'd1;
            if (e_computing) perf_cycles_active  <= perf_cycles_active + 64'd1;

            case (e_state)
                E_IDLE: if (!cmd_empty && !cmd_pop) begin
                    cur_cmd <= cmd_queue[cmd_rd_ptr];
                    item    <= 0;
                    word    <= 0;
                    e_state <= E_W_REQ;
                end
                // ---- weights: rows N-1 .. 0 so that weights[r] == RAM row r
                E_W_REQ: e_state <= E_W_CAP;   // port B read issued (comb, below)
                E_W_CAP: begin
                    row_buf[(word*32) +: ((ROW_WIDTH < 32) ? ROW_WIDTH : 32)] <= ram_dout_B[((ROW_WIDTH < 32) ? ROW_WIDTH : 32)-1:0];
                    if (word == WORDS_PER_ROW-1) e_state <= E_W_SHIFT;
                    else begin word <= word + 1'b1; e_state <= E_W_REQ; end
                end
                E_W_SHIFT: begin
                    arr_load <= 1'b1;
                    word     <= 0;
                    if (item == ARRAY_SIZE-1) begin item <= 0; e_state <= E_A_REQ; end
                    else begin item <= item + 1'b1; e_state <= E_W_REQ; end
                end
                // ---- activation vector
                E_A_REQ: e_state <= E_A_CAP;
                E_A_CAP: begin
                    act_reg[(word*32) +: ((ROW_WIDTH < 32) ? ROW_WIDTH : 32)] <= ram_dout_B[((ROW_WIDTH < 32) ? ROW_WIDTH : 32)-1:0];
                    if (word == WORDS_PER_ROW-1) begin
                        item <= 0;
                        e_state <= cur_bias ? E_B_REQ : E_COMPUTE;
                    end else begin word <= word + 1'b1; e_state <= E_A_REQ; end
                end
                // ---- bias (only fetched when enabled)
                E_B_REQ: e_state <= E_B_CAP;
                E_B_CAP: begin
                    bias_reg[(item*ACCUM_WIDTH) +: ACCUM_WIDTH] <= ram_dout_B;
                    if (item == ARRAY_SIZE-1) e_state <= E_COMPUTE;
                    else begin item <= item + 1'b1; e_state <= E_B_REQ; end
                end
                // ---- compute: hold enable until out_valid
                E_COMPUTE: begin
                    arr_enable <= 1'b1;
                    if (arr_enable && arr_valid) begin
                        arr_enable <= 1'b0;
                        out_reg    <= arr_out;
                        item       <= 0;
                        e_state    <= E_WRITE;
                    end
                end
                // ---- write results back into the same buffer
                E_WRITE: begin   // port B write (comb, below)
                    if (item == ARRAY_SIZE-1) e_state <= E_DONE;
                    else item <= item + 1'b1;
                end
                E_DONE: begin
                    cmd_pop        <= 1'b1;
                    irq            <= 1'b1;
                    perf_cmds_done <= perf_cmds_done + 32'd1;
                    e_state        <= E_IDLE;
                end
                default: e_state <= E_IDLE;
            endcase
        end
    end

    // Port B (engine) drives: combinational from engine state so the RAM's
    // 1-cycle read latency lines up with the *_CAP states.
    always @(*) begin
        ram_ena_B  = 1'b0;
        ram_we_B   = 1'b0;
        ram_addr_B = buf_base;
        ram_din_B  = out_reg[(item*ACCUM_WIDTH) +: 32];
        case (e_state)
            E_W_REQ: begin ram_ena_B = 1'b1; ram_addr_B = buf_base + OFF_W + (ARRAY_SIZE-1-item) * WORDS_PER_ROW + word; end
            E_A_REQ: begin ram_ena_B = 1'b1; ram_addr_B = buf_base + OFF_ACT + word; end
            E_B_REQ: begin ram_ena_B = 1'b1; ram_addr_B = buf_base + OFF_BIAS + item; end
            E_WRITE: begin ram_ena_B = 1'b1; ram_we_B = 1'b1; ram_addr_B = buf_base + OFF_OUT + item; end
            default: ;
        endcase
    end

    // Unused AXI sideband inputs
    wire _unused_ok = &{1'b0, S_AWLEN, S_AWSIZE, S_AWLOCK, S_AWCACHE, S_AWPROT, S_AWQOS,
                        S_WSTRB, S_ARSIZE, S_ARLOCK, S_ARCACHE, S_ARPROT, S_ARQOS,
                        ctrl_shadow[0], 1'b0};

endmodule
