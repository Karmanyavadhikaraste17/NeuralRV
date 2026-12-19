with open('tb_soc_top_pipeline.v', 'r') as f:
    text = f.read()
import re
text = re.sub(r'reg \[31:0\] last_pc;', 'reg [31:0] last_pc = 32\'hFFFFFFFF;', text)
with open('tb_soc_top_pipeline.v', 'w') as f:
    f.write(text)
