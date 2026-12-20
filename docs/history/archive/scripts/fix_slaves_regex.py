import re

with open('rtl/soc_top_pipeline.v', 'r') as f:
    text = f.read()

# We want to replace formal port names like .S9_AWID(S9_AWID) with .S_AWID(S9_AWID)
# ONLY inside specific module instantiations.

def fix_instantiation(text, module_name, inst_name, num):
    # Find the block from the start of instantiation to the semicolon
    pattern = rf'(\b{module_name}\b\s*(?:#\([^)]*\)\s*)?{inst_name}\s*\([^;]+;)'
    
    def repl(m):
        block = m.group(1)
        # Inside this block, replace .S<num>_<PORT> with .S_<PORT>
        # Match .S{num}_(something)(
        block = re.sub(rf'\.S{num}_([A-Z]+)\s*\(', r'.S_\1(', block)
        return block

    return re.sub(pattern, repl, text, flags=re.DOTALL)

text = fix_instantiation(text, 'sd_mmc_controller', 'u_sd', 9)
text = fix_instantiation(text, 'eth_mac_controller', 'u_eth', 10)
text = fix_instantiation(text, 'spi_qspi_controller', 'u_spi', 11)
text = fix_instantiation(text, 'mipi_csi2_rx', 'u_mipi', 12)

with open('rtl/soc_top_pipeline.v', 'w') as f:
    f.write(text)
