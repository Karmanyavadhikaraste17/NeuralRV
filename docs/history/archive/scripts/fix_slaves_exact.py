import re

with open('rtl/soc_top_pipeline.v', 'r') as f:
    text = f.read()

# Since I know the exact lines, I will just replace them blindly, BUT I will only replace the ones inside u_sd, u_eth, u_spi, u_mipi.
# Actually, I can just replace .S9_ with .S_ in the block of u_sd, etc.
# Let's split by module instantiation:

def fix_block(text, inst_name, num):
    idx = text.find(inst_name + ' (')
    if idx == -1:
        idx = text.find(inst_name + '  (')
    if idx == -1:
        idx = text.find(inst_name + '\n')
    if idx == -1:
        idx = text.find(inst_name)
    
    end_idx = text.find(';', idx)
    
    block = text[idx:end_idx]
    block = re.sub(rf'\.S{num}_([A-Z]+)\(', r'.S_\1(', block)
    
    return text[:idx] + block + text[end_idx:]

text = fix_block(text, 'u_sd', 9)
text = fix_block(text, 'u_eth', 10)
text = fix_block(text, 'u_spi', 11)
text = fix_block(text, 'u_mipi', 12)

with open('rtl/soc_top_pipeline.v', 'w') as f:
    f.write(text)
