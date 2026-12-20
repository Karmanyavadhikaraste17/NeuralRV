import re

with open('rtl/axi4_npu_slave.v', 'r') as f:
    text = f.read()

# 1. Find the COMPUTE FSM declarations and remove them from their original spot
compute_decls = re.search(r'(    localparam CP_IDLE.*?\n    wire \[8:0\] compute_base_out    = compute_buf_sel \? BASE_OUT_B : BASE_OUT_A;\n)', text, re.DOTALL).group(1)
text = text.replace(compute_decls, '')

# 2. Find the start of the LOAD FSM declarations and insert the COMPUTE FSM declarations above it
text = text.replace('    localparam LD_IDLE = 0,', compute_decls + '\n    localparam LD_IDLE = 0,')

# 3. Find the end of the LOAD FSM always block, and the start of the COMPUTE FSM always block, and merge them
end_of_load = """            endcase
        end
    end

    // =====================================================================
    // COMPUTE FSM - Runs independently, can overlap with loading
    // =====================================================================

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin"""

replacement = """            endcase
            // COMPUTE FSM LOGIC (Merged into same always block to prevent multiple drivers on act_buf_A)"""

# 4. Now we need to move the reset logic from COMPUTE into the LOAD reset block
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
            irq <= 0;"""

load_reset = """            load_word_idx <= 0;
            sys_load_wt_A <= 0;
            sys_load_wt_B <= 0;"""

text = text.replace(load_reset, load_reset + '\n' + compute_reset)

# 5. Remove the end_of_load part and replace with the else logic of compute
text = text.replace(end_of_load + '\n' + compute_reset, """            endcase

            sys_enable_A <= 0;
            sys_enable_B <= 0;
            sys_clear_A <= 0;
            sys_clear_B <= 0;
            cmd_complete_pulse <= 0;
            irq <= 0;
            cp_ram_ena_B <= 0; cp_ram_we_B <= 0;

            case (compute_state)""")

# Wait, there's an extra "        end else begin" from the compute block that we need to remove
text = text.replace("""        end else begin
            sys_enable_A <= 0;""", """            sys_enable_A <= 0;""")

with open('rtl/axi4_npu_slave.v', 'w') as f:
    f.write(text)

