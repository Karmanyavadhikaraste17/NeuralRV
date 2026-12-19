import sys

with open('../rtl/cpu_core_pipeline.v', 'r') as f:
    lines = f.readlines()

new_lines = []
in_fetch_logic = False
skip_mode = False

for i, line in enumerate(lines):
    if 'wire ar_fire = M_I_ARVALID && M_I_ARREADY;' in line:
        skip_mode = True
        new_lines.append(
            "    wire [31:0] icache_rdata;\n"
            "    wire icache_hit, icache_miss;\n"
            "    l1_icache #(.ID_WIDTH(ID_WIDTH)) u_icache (\n"
            "        .clk(clk), .rst_n(rst_n), .flush(ex_flush || trap_take || mret_take),\n"
            "        .cpu_addr(pc),\n"
            "        .cpu_req(!pipeline_stall && !trap_take && !mret_take && !ex_flush),\n"
            "        .cpu_rdata(icache_rdata),\n"
            "        .cpu_hit(icache_hit),\n"
            "        .cpu_miss(icache_miss),\n"
            "        .M_ARID(M_I_ARID), .M_ARADDR(M_I_ARADDR), .M_ARLEN(M_I_ARLEN),\n"
            "        .M_ARSIZE(M_I_ARSIZE), .M_ARBURST(M_I_ARBURST), .M_ARLOCK(M_I_ARCACHE[0]),\n"
            "        .M_ARCACHE(M_I_ARCACHE), .M_ARPROT(M_I_ARPROT), .M_ARQOS(M_I_ARQOS),\n"
            "        .M_ARVALID(M_I_ARVALID), .M_ARREADY(M_I_ARREADY),\n"
            "        .M_RID(M_I_RID), .M_RDATA(M_I_RDATA), .M_RRESP(M_I_RRESP),\n"
            "        .M_RLAST(M_I_RLAST), .M_RVALID(M_I_RVALID), .M_RREADY(M_I_RREADY)\n"
            "    );\n"
            "    wire if_fire = icache_hit && !pipeline_stall && !trap_take && !mret_take && !ex_flush;\n"
            "    wire if_stall = icache_miss;\n"
            "    wire stall_ifid = pipeline_stall;\n"
        )
    if 'assign M_I_RREADY  = if_pending && !pipeline_stall;' in line:
        skip_mode = False
        continue
    
    if skip_mode:
        continue
        
    if 'reg if_pending;' in line:
        continue
    if 'reg [31:0] ar_pc_reg;' in line:
        continue
    
    if 'if (!rst_n) if_pending <= 1''b0;' in line:
        continue
    if 'else if (ex_flush || trap_take || mret_take) if_pending <= 1''b0;' in line:
        continue
    if 'else if (ar_fire) if_pending <= 1''b1;' in line:
        continue
    if 'else if (r_fire) if_pending <= 1''b0;' in line:
        continue
        
    if 'if (!rst_n) ar_pc_reg <= 32''d0;' in line:
        continue
    if 'else if (ar_fire) ar_pc_reg <= pc;' in line:
        continue
        
    if 'pc <= ar_pc_reg + 32''d4;' in line:
        new_lines.append("                pc <= pc + 32'd4;\n")
        continue
    if 'ifid_pc <= ar_pc_reg;' in line:
        new_lines.append("                ifid_pc <= pc;\n")
        continue
    if 'ifid_pc_plus4 <= ar_pc_reg + 32''d4;' in line:
        new_lines.append("                ifid_pc_plus4 <= pc + 32'd4;\n")
        continue
    if 'ifid_instr <= M_I_RDATA;' in line:
        new_lines.append("                ifid_instr <= icache_rdata;\n")
        continue
        
    if 'end else if (ar_fire) begin' in line:
        new_lines.append("        end else if (stall_ifid) begin\n")
        new_lines.append("            // hold\n")
        skip_mode = True
        continue
        
    if skip_mode and 'end else if (stall_ifid) begin' in line:
        skip_mode = False
        continue

    new_lines.append(line)

with open('../rtl/cpu_core_pipeline.v', 'w') as f:
    f.writelines(new_lines)
