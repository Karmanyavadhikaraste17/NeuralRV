with open('rtl/soc_top_pipeline.v', 'r') as f:
    text = f.read()

# I will find the u_interconnect block and fix S9-S12 formal ports
start_idx = text.find('u_interconnect (')
if start_idx == -1:
    start_idx = text.find('u_interconnect')

end_idx = text.find(';', start_idx)
block = text[start_idx:end_idx]

import re
# Inside this block, replace .S_AWID(S9_AWID) with .S9_AWID(S9_AWID)
# Actually, replace .S_ with .S{num}_ depending on the signal inside the paren
def repl(m):
    # m.group(1) is the port name (e.g. AWID)
    # m.group(2) is the number (e.g. 9)
    # m.group(3) is the rest of the signal name
    return f'.S{m.group(2)}_{m.group(1)}(S{m.group(2)}{m.group(3)})'

block = re.sub(r'\.S_([A-Z]+)\(S(\d+)(_[A-Z]+)\)', repl, block)

text = text[:start_idx] + block + text[end_idx:]

with open('rtl/soc_top_pipeline.v', 'w') as f:
    f.write(text)
