// -----------------------------------------------------------------------
// axi4_npu_slave.v - Autonomous NPU Slave with Ping-Pong Local Memory
//
// Memory Map (Base 0x8000_3000):
//   0x000 - 0x3FF: Buffer 0 (1 KB)
//   0x400 - 0x7FF: Buffer 1 (1 KB)
//   0x800: CTRL (RW) - [0]=START, [1]=BUFFER_SEL (0=Buf0, 1=Buf1)
//                      [2]=ENABLE_BIAS, [3]=ENABLE_RELU
//   0x804: STATUS (RO) - [0]=BUSY
//
// Inside each buffer:
//   Word 0-3:   Weights (4 rows)
//   Word 4:     Activations (4 values packed)
//   Word 5-8:   Bias (4 values, 32-bit each)
//   Word 9-12:  Outputs (4 values, 32-bit each)
// -----------------------------------------------------------------------
module axi4_npu_slave #(
    parameter ARRAY_SIZE  = 4,
    parameter DATA_WIDTH  = 8,
    parameter ACCUM_WIDTH = 32,
    parameter ID_WIDTH    = 4
) (
    input  wire clk,
    input  wire rst_n,
    
    // Full AXI4 slave port
    input  wire [ID_WIDTH-1:0] S_AWID,   input wire [31:0] S_AWADDR,
    input  wire [7:0] S_AWLEN, input wire [2:0] S_AWSIZE, input wire [1:0] S_AWBURST,
    input  wire S_AWLOCK, input wire [3:0] S_AWCACHE, input wire [2:0] S_AWPROT, input wire [3:0] S_AWQOS,
    input  wire S_AWVALID, output wire S_AWREADY,
    
    input  wire [31:0] S_WDATA, input wire [3:0] S_WSTRB, input wire S_WLAST,
    input  wire S_WVALID, output wire S_WREADY,
    
    output reg  [ID_WIDTH-1:0] S_BID, output wire [1:0] S_BRESP,
    output reg  S_BVALID, input wire S_BREADY,
    
    input  wire [ID_WIDTH-1:0] S_ARID, input wire [31:0] S_ARADDR,
    input  wire [7:0] S_ARLEN, input wire [2:0] S_ARSIZE, input wire [1:0] S_ARBURST,
    input  wire S_ARLOCK, input wire [3:0] S_ARCACHE, input wire [2:0] S_ARPROT, input wire [3:0] S_ARQOS,
    input  wire S_ARVALID, output wire S_ARREADY,
    
    output reg  [ID_WIDTH-1:0] S_RID, output reg [31:0] S_RDATA,
    output wire [1:0] S_RRESP, output wire S_RLAST,
    output reg  S_RVALID, input wire S_RREADY,
    
    // IRQ
    output reg irq
);
    assign S_BRESP = 2'b00;
    assign S_RRESP = 2'b00;
    assign S_RLAST = 1'b1;

    // ---- Control Registers ----
    reg  npu_busy;
    reg  buf_sel;
    reg  en_bias;
    reg  en_relu;
    reg  start_pulse;

    // ---- RAM Port A (CPU) ----
    wire        ram_ena_A;
    wire        ram_we_A;
    wire [8:0]  ram_addr_A;
    wire [31:0] ram_din_A;
    wire [31:0] ram_dout_A;

    // ---- RAM Port B (NPU FSM) ----
    reg         ram_ena_B;
    reg         ram_we_B;
    reg  [8:0]  ram_addr_B;
    reg  [31:0] ram_din_B;
    wire [31:0] ram_dout_B;

    npu_local_ram u_local_ram (
        .clk(clk),
        .ena_A(ram_ena_A), .we_A(ram_we_A), .addr_A(ram_addr_A), .din_A(ram_din_A), .dout_A(ram_dout_A),
        .ena_B(ram_ena_B), .we_B(ram_we_B), .addr_B(ram_addr_B), .din_B(ram_din_B), .dout_B(ram_dout_B)
    );

    // ---- Decoupled write FSM ----
    reg        aw_received, w_received;
    reg [31:0] aw_addr_r, w_data_r;

    assign S_AWREADY = !S_BVALID && !aw_received;
    assign S_WREADY  = !S_BVALID && !w_received;
    wire do_write = aw_received && w_received;

    // CPU RAM mapping: 0x000 to 0x7FF. Word addr is bit [10:2] = 9 bits.
    wire is_ram_write = do_write && (aw_addr_r[11] == 1'b0);
    wire is_cmd_write = do_write && (aw_addr_r[11:0] == 12'h800);

    assign ram_ena_A  = S_ARVALID || is_ram_write;
    assign ram_we_A   = is_ram_write;
    assign ram_addr_A = is_ram_write ? aw_addr_r[10:2] : S_ARADDR[10:2];
    assign ram_din_A  = w_data_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_received <= 1'b0;
            w_received  <= 1'b0;
            S_BVALID    <= 1'b0;
            S_BID       <= 0;
            start_pulse <= 1'b0;
            buf_sel     <= 1'b0;
            en_bias     <= 1'b0;
            en_relu     <= 1'b0;
        end else begin
            start_pulse <= 1'b0; // self-clearing
            
            if (S_AWVALID && S_AWREADY) begin
                aw_received <= 1'b1;
                aw_addr_r   <= S_AWADDR;
                S_BID       <= S_AWID;
            end
            if (S_WVALID && S_WREADY) begin
                w_received <= 1'b1;
                w_data_r   <= S_WDATA;
            end
            if (do_write) begin
                aw_received <= 1'b0;
                w_received  <= 1'b0;
                S_BVALID    <= 1'b1;
                
                if (is_cmd_write) begin
                    start_pulse <= w_data_r[0];
                    buf_sel     <= w_data_r[1];
                    en_bias     <= w_data_r[2];
                    en_relu     <= w_data_r[3];
                end
            end
            if (S_BVALID && S_BREADY) S_BVALID <= 1'b0;
        end
    end

    // ---- Read FSM ----
    assign S_ARREADY = !S_RVALID || S_RREADY;
    reg r_pending;
    reg is_ram_read_r;
    reg is_status_read_r;
    reg is_ctrl_read_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            S_RVALID <= 1'b0;
            S_RID    <= 0;
            S_RDATA  <= 32'd0;
            r_pending <= 1'b0;
            is_ram_read_r <= 1'b0;
            is_status_read_r <= 1'b0;
            is_ctrl_read_r <= 1'b0;
        end else begin
            if (S_ARVALID && S_ARREADY) begin
                r_pending <= 1'b1;
                S_RID <= S_ARID;
                is_ram_read_r <= (S_ARADDR[11] == 1'b0);
                is_ctrl_read_r <= (S_ARADDR[11:0] == 12'h800);
                is_status_read_r <= (S_ARADDR[11:0] == 12'h804);
            end else if (r_pending) begin
                r_pending <= 1'b0;
                S_RVALID <= 1'b1;
                if (is_ram_read_r)         S_RDATA <= ram_dout_A;
                else if (is_ctrl_read_r)   S_RDATA <= {28'd0, en_relu, en_bias, buf_sel, 1'b0};
                else if (is_status_read_r) S_RDATA <= {31'd0, npu_busy};
                else                       S_RDATA <= 32'hDEAD_BEEF;
            end else if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end

    // ---- NPU Controller FSM ----
    // This state machine feeds the systolic array from the local RAM.
    
    localparam ST_IDLE       = 0;
    localparam ST_FETCH_W0   = 1;
    localparam ST_FETCH_W1   = 2;
    localparam ST_FETCH_W2   = 3;
    localparam ST_FETCH_W3   = 4;
    localparam ST_FETCH_ACT  = 5;
    localparam ST_FETCH_B0   = 6;
    localparam ST_FETCH_B1   = 7;
    localparam ST_FETCH_B2   = 8;
    localparam ST_FETCH_B3   = 9;
    localparam ST_COMPUTE    = 10;
    localparam ST_WAIT       = 11;
    localparam ST_STORE_0    = 12;
    localparam ST_STORE_1    = 13;
    localparam ST_STORE_2    = 14;
    localparam ST_STORE_3    = 15;
    localparam ST_DONE       = 16;

    reg [4:0] state;
    
    reg        sys_enable, sys_load_wt, sys_clear;
    reg [31:0] sys_weight, sys_act;
    reg [31:0] sys_bias [0:3];
    wire [127:0] sys_accum_out;
    wire sys_out_valid;

    npu_systolic_array #(
        .ARRAY_SIZE(ARRAY_SIZE), .DATA_WIDTH(DATA_WIDTH), .ACCUM_WIDTH(ACCUM_WIDTH)
    ) u_npu (
        .clk(clk), .rst_n(rst_n & ~sys_clear),
        .enable(sys_enable),
        .load_weights(sys_load_wt),
        .weight_in(sys_weight),
        .activation_in(sys_act),
        .bias_in({sys_bias[3], sys_bias[2], sys_bias[1], sys_bias[0]}),
        .enable_bias(en_bias),
        .enable_relu(en_relu),
        .accum_out(sys_accum_out),
        .out_valid(sys_out_valid)
    );

    wire [8:0] base_addr = buf_sel ? 9'h100 : 9'h000;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_IDLE;
            npu_busy <= 1'b0;
            irq <= 1'b0;
            
            ram_ena_B <= 1'b0;
            ram_we_B <= 1'b0;
            ram_addr_B <= 0;
            ram_din_B <= 0;
            
            sys_enable <= 1'b0;
            sys_load_wt <= 1'b0;
            sys_clear <= 1'b0;
            sys_weight <= 0;
            sys_act <= 0;
            sys_bias[0] <= 0; sys_bias[1] <= 0; sys_bias[2] <= 0; sys_bias[3] <= 0;
        end else begin
            ram_ena_B <= 1'b0;
            ram_we_B <= 1'b0;
            sys_load_wt <= 1'b0;
            sys_clear <= 1'b0;
            sys_enable <= 1'b0;
            irq <= 1'b0;
            
            case (state)
                ST_IDLE: begin
                    if (start_pulse) begin
                        npu_busy <= 1'b1;
                        sys_clear <= 1'b1;
                        ram_ena_B <= 1'b1;
                        ram_addr_B <= base_addr + 0; // Fetch W0
                        state <= ST_FETCH_W0;
                    end
                end
                
                ST_FETCH_W0: begin
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 1; // Fetch W1
                    state <= ST_FETCH_W1;
                end
                
                ST_FETCH_W1: begin
                    sys_weight <= ram_dout_B; // W0 ready
                    sys_load_wt <= 1'b1;
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 2; // Fetch W2
                    state <= ST_FETCH_W2;
                end
                
                ST_FETCH_W2: begin
                    sys_weight <= ram_dout_B; // W1 ready
                    sys_load_wt <= 1'b1;
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 3; // Fetch W3
                    state <= ST_FETCH_W3;
                end
                
                ST_FETCH_W3: begin
                    sys_weight <= ram_dout_B; // W2 ready
                    sys_load_wt <= 1'b1;
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 4; // Fetch Act
                    state <= ST_FETCH_ACT;
                end
                
                ST_FETCH_ACT: begin
                    sys_weight <= ram_dout_B; // W3 ready
                    sys_load_wt <= 1'b1;
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 5; // Fetch B0
                    state <= ST_FETCH_B0;
                end
                
                ST_FETCH_B0: begin
                    sys_act <= ram_dout_B; // Act ready
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 6; // Fetch B1
                    state <= ST_FETCH_B1;
                end
                
                ST_FETCH_B1: begin
                    sys_bias[0] <= ram_dout_B; // B0 ready
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 7; // Fetch B2
                    state <= ST_FETCH_B2;
                end
                
                ST_FETCH_B2: begin
                    sys_bias[1] <= ram_dout_B; // B1 ready
                    ram_ena_B <= 1'b1;
                    ram_addr_B <= base_addr + 8; // Fetch B3
                    state <= ST_FETCH_B3;
                end
                
                ST_FETCH_B3: begin
                    sys_bias[2] <= ram_dout_B; // B2 ready
                    // Trigger NPU
                    sys_enable <= 1'b1;
                    state <= ST_COMPUTE;
                end
                
                ST_COMPUTE: begin
                    sys_bias[3] <= ram_dout_B; // B3 ready
                    state <= ST_WAIT;
                end
                
                ST_WAIT: begin
                    if (sys_out_valid) begin
                        ram_ena_B <= 1'b1;
                        ram_we_B <= 1'b1;
                        ram_addr_B <= base_addr + 9; // Store Out0
                        ram_din_B <= sys_accum_out[31:0];
                        state <= ST_STORE_0;
                    end
                end
                
                ST_STORE_0: begin
                    ram_ena_B <= 1'b1;
                    ram_we_B <= 1'b1;
                    ram_addr_B <= base_addr + 10; // Store Out1
                    ram_din_B <= sys_accum_out[63:32];
                    state <= ST_STORE_1;
                end
                
                ST_STORE_1: begin
                    ram_ena_B <= 1'b1;
                    ram_we_B <= 1'b1;
                    ram_addr_B <= base_addr + 11; // Store Out2
                    ram_din_B <= sys_accum_out[95:64];
                    state <= ST_STORE_2;
                end
                
                ST_STORE_2: begin
                    ram_ena_B <= 1'b1;
                    ram_we_B <= 1'b1;
                    ram_addr_B <= base_addr + 12; // Store Out3
                    ram_din_B <= sys_accum_out[127:96];
                    state <= ST_STORE_3;
                end
                
                ST_STORE_3: begin
                    state <= ST_DONE;
                end
                
                ST_DONE: begin
                    npu_busy <= 1'b0;
                    irq <= 1'b1; // pulse interrupt
                    state <= ST_IDLE;
                end
                
                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
