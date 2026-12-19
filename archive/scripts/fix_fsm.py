import re

with open('rtl/axi4_npu_slave.v', 'r') as f:
    text = f.read()

# 1. Pull the COMPUTE FSM localparams and regs ABOVE the load_state block
compute_vars = """    localparam CP_IDLE = 0, CP_WAIT_DATA = 1, CP_STREAM_A_REQ = 2, CP_STREAM_A_WAIT = 3,
               CP_COMPUTE = 4, CP_WRITE = 5, CP_SWAP = 6;
    reg [3:0] compute_state;
    reg [31:0] compute_item_idx;
    reg [(ARRAY_SIZE*ACCUM_WIDTH)-1:0] shift_accum;
    wire [8:0] compute_base_weight = compute_buf_sel ? BASE_WEIGHT_B : BASE_WEIGHT_A;
    wire [8:0] compute_base_act    = compute_buf_sel ? BASE_ACT_B : BASE_ACT_A;
    wire [8:0] compute_base_out    = compute_buf_sel ? BASE_OUT_B : BASE_OUT_A;"""

text = text.replace(compute_vars, '') # Remove from original spot

text = text.replace('    localparam LD_IDLE = 0,', compute_vars + '\n\n    localparam LD_IDLE = 0,')


# 2. Find the exact boundary between the two always blocks and merge them
boundary = """            endcase
        end
    end

    // =====================================================================
    // COMPUTE FSM - Runs independently, can overlap with loading
    // =====================================================================


    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            compute_state <= CP_IDLE;
            compute_buf_busy <= 0;
            compute_buf_sel <= 0;
            compute_item_idx <= 0;
            shift_accum <= 0;
            sys_enable_A <= 0;
            sys_enable_B <= 0;
            sys_clear_A <= 0;
            sys_clear_B <= 0;
            cmd_complete_pulse <= 0;
            npu_busy <= 0;
            cp_ram_ena_B <= 0; cp_ram_we_B <= 0; cp_ram_addr_B <= 0; cp_ram_din_B <= 0;
            irq <= 0;
        end else begin
            sys_enable_A <= 0;
            sys_enable_B <= 0;
            sys_clear_A <= 0;
            sys_clear_B <= 0;
            cmd_complete_pulse <= 0;
            irq <= 0;
            cp_ram_ena_B <= 0; cp_ram_we_B <= 0;

            case (compute_state)"""

new_boundary = """            endcase
            // =====================================================================
            // COMPUTE FSM - Merged into single block to prevent multi-driver
            // =====================================================================
            sys_enable_A <= 0;
            sys_enable_B <= 0;
            sys_clear_A <= 0;
            sys_clear_B <= 0;
            cmd_complete_pulse <= 0;
            irq <= 0;
            cp_ram_ena_B <= 0; cp_ram_we_B <= 0;

            case (compute_state)"""

text = text.replace(boundary, new_boundary)


# 3. Add the compute reset signals to the first reset block
load_reset = """            load_word_idx <= 0;
            sys_load_wt_A <= 0;
            sys_load_wt_B <= 0;"""

compute_reset = """            compute_state <= CP_IDLE;
            compute_buf_busy <= 0;
            compute_buf_sel <= 0;
            compute_item_idx <= 0;
            shift_accum <= 0;
            sys_enable_A <= 0;
            sys_enable_B <= 0;
            sys_clear_A <= 0;
            sys_clear_B <= 0;
            cmd_complete_pulse <= 0;
            npu_busy <= 0;
            cp_ram_ena_B <= 0; cp_ram_we_B <= 0; cp_ram_addr_B <= 0; cp_ram_din_B <= 0;
            irq <= 0;"""

text = text.replace(load_reset, load_reset + '\n' + compute_reset)

with open('rtl/axi4_npu_slave.v', 'w') as f:
    f.write(text)

