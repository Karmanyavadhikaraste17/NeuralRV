import re

with open('rtl/axi4_npu_slave.v', 'r') as f:
    text = f.read()

# Fix Port A Multiple Drivers
text = text.replace('reg ram_ena_A, ram_we_A; reg [8:0] ram_addr_A; reg [31:0] ram_din_A;',
                    'wire ram_ena_A, ram_we_A; wire [8:0] ram_addr_A; wire [31:0] ram_din_A;\n' +
                    '    reg wr_ram_ena_A, wr_ram_we_A; reg [8:0] wr_ram_addr_A; reg [31:0] wr_ram_din_A;\n' +
                    '    reg rd_ram_ena_A; reg [8:0] rd_ram_addr_A;\n' +
                    '    assign ram_ena_A = wr_ram_ena_A | rd_ram_ena_A;\n' +
                    '    assign ram_we_A = wr_ram_we_A;\n' +
                    '    assign ram_addr_A = wr_ram_ena_A ? wr_ram_addr_A : rd_ram_addr_A;\n' +
                    '    assign ram_din_A = wr_ram_din_A;')

text = text.replace('ram_ena_A <= 0; ram_we_A <= 0; S_BID <= 0;', 'wr_ram_ena_A <= 0; wr_ram_we_A <= 0; S_BID <= 0;')
text = text.replace('ram_ena_A <= 0; ram_we_A <= 0;\n', 'wr_ram_ena_A <= 0; wr_ram_we_A <= 0;\n')
text = text.replace('ram_ena_A <= 1; ram_we_A <= 1; ram_addr_A <= awaddr_r[10:2]; ram_din_A <= w_data_r;', 
                    'wr_ram_ena_A <= 1; wr_ram_we_A <= 1; wr_ram_addr_A <= awaddr_r[10:2]; wr_ram_din_A <= w_data_r;')

text = text.replace('is_perf_load_lo <= (S_ARADDR[11:0] == 12''h818);\n                is_perf_load_hi <= (S_ARADDR[11:0] == 12''h81C);\n\n                if (S_ARADDR[11:0] < 12''h800) begin \n                    ram_ena_A <= 1; ram_we_A <= 0; ram_addr_A <= S_ARADDR[10:2]; \n                end',
                    'is_perf_load_lo <= (S_ARADDR[11:0] == 12''h818);\n                is_perf_load_hi <= (S_ARADDR[11:0] == 12''h81C);\n\n                if (S_ARADDR[11:0] < 12''h800) begin \n                    rd_ram_ena_A <= 1; rd_ram_addr_A <= S_ARADDR[10:2]; \n                end')
text = text.replace('r_pending <= 0; S_RID <= 0; S_RDATA <= 0; S_RLAST <= 0; araddr_r <= 0; arid_r <= 0;',
                    'r_pending <= 0; S_RID <= 0; S_RDATA <= 0; S_RLAST <= 0; araddr_r <= 0; arid_r <= 0;\n            rd_ram_ena_A <= 0; rd_ram_addr_A <= 0;')
text = text.replace('araddr_r <= S_ARADDR; arid_r <= S_ARID; r_pending <= 1;',
                    'araddr_r <= S_ARADDR; arid_r <= S_ARID; r_pending <= 1;\n                rd_ram_ena_A <= 0;')
text = text.replace('if (is_status_read) S_RDATA <= status_reg;',
                    'rd_ram_ena_A <= 0;\n                if (is_status_read) S_RDATA <= status_reg;')

# Fix Port B Multiple Drivers
text = text.replace('reg ram_ena_B, ram_we_B; reg [8:0] ram_addr_B; reg [31:0] ram_din_B;',
                    'wire ram_ena_B, ram_we_B; wire [8:0] ram_addr_B; wire [31:0] ram_din_B;\n' +
                    '    reg load_ram_ena_B; reg [8:0] load_ram_addr_B;\n' +
                    '    reg cp_ram_ena_B, cp_ram_we_B; reg [8:0] cp_ram_addr_B; reg [31:0] cp_ram_din_B;\n' +
                    '    assign ram_ena_B = load_ram_ena_B | cp_ram_ena_B;\n' +
                    '    assign ram_we_B = cp_ram_we_B;\n' +
                    '    assign ram_addr_B = load_ram_ena_B ? load_ram_addr_B : cp_ram_addr_B;\n' +
                    '    assign ram_din_B = cp_ram_din_B;')


# Replace load ram references
text = text.replace('ram_ena_B <= 1;\n                    ram_addr_B <= load_base_weight + load_item_idx * WORDS_PER_ROW + load_word_idx;',
                    'load_ram_ena_B <= 1;\n                    load_ram_addr_B <= load_base_weight + load_item_idx * WORDS_PER_ROW + load_word_idx;')
text = text.replace('ram_ena_B <= 1;\n                    ram_addr_B <= load_base_act + load_word_idx;',
                    'load_ram_ena_B <= 1;\n                    load_ram_addr_B <= load_base_act + load_word_idx;')
text = text.replace('ram_ena_B <= 1;\n                    ram_addr_B <= load_base_bias + load_item_idx;',
                    'load_ram_ena_B <= 1;\n                    load_ram_addr_B <= load_base_bias + load_item_idx;')

text = text.replace('sys_load_wt_B <= 0;\n        end else begin',
                    'sys_load_wt_B <= 0;\n            load_ram_ena_B <= 0; load_ram_addr_B <= 0;\n        end else begin')
text = text.replace('sys_load_wt_B <= 0;\n\n            case (load_state)',
                    'sys_load_wt_B <= 0;\n            load_ram_ena_B <= 0;\n\n            case (load_state)')


# Replace compute ram references
text = text.replace('ram_ena_B <= 1;\n                    ram_addr_B <= compute_base_act + compute_item_idx;',
                    'cp_ram_ena_B <= 1;\n                    cp_ram_addr_B <= compute_base_act + compute_item_idx;')
text = text.replace('ram_ena_B <= 1;\n                    ram_we_B <= 1;\n                    ram_addr_B <= compute_base_out + compute_item_idx;\n                    ram_din_B <= shift_accum[31:0];',
                    'cp_ram_ena_B <= 1;\n                    cp_ram_we_B <= 1;\n                    cp_ram_addr_B <= compute_base_out + compute_item_idx;\n                    cp_ram_din_B <= shift_accum[31:0];')

text = text.replace('cmd_complete_pulse <= 0;\n            npu_busy <= 0;',
                    'cmd_complete_pulse <= 0;\n            npu_busy <= 0;\n            cp_ram_ena_B <= 0; cp_ram_we_B <= 0; cp_ram_addr_B <= 0; cp_ram_din_B <= 0;')
text = text.replace('cmd_complete_pulse <= 0;\n            irq <= 0;\n\n            case (compute_state)',
                    'cmd_complete_pulse <= 0;\n            irq <= 0;\n            cp_ram_ena_B <= 0; cp_ram_we_B <= 0;\n\n            case (compute_state)')


with open('rtl/axi4_npu_slave.v', 'w') as f:
    f.write(text)

