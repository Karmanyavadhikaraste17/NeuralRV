with open('rtl/axi4_interconnect.v', 'r') as f:
    text = f.read()

text = text.replace('\timescale', '	imescale')
text = '	imescale 1ns / 1ps\n' + text.split('\n', 1)[1]

with open('rtl/axi4_interconnect.v', 'w') as f:
    f.write(text)
