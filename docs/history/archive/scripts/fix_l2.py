import re

with open('rtl/soc_top_pipeline.v', 'r') as f:
    text = f.read()

# Replace l2_cache instantiation block entirely
text = re.sub(r'    l2_cache #\(\.ID_WIDTH\(ID_WIDTH\)\) u_l2_cache \([\s\S]*?    \);\n', '', text)

with open('rtl/soc_top_pipeline.v', 'w') as f:
    f.write(text)
