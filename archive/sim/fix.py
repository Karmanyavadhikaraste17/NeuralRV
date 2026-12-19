
with open("tb_soc_top_pipeline.v", "r") as f:
    text = f.read()
import re
text = re.sub(r"    reg \[31:0\] last_pc;\n.*?end\n\n", "", text, flags=re.DOTALL)
with open("tb_soc_top_pipeline.v", "w") as f:
    f.write(text)

