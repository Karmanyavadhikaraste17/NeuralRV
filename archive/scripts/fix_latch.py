import os

files = ['rtl/sd_mmc_controller.v', 'rtl/eth_mac_controller.v', 'rtl/spi_qspi_controller.v', 'rtl/mipi_csi2_rx.v', 'rtl/l2_cache_mesi.v']

for file in files:
    with open(file, 'r') as f:
        content = f.read()
    
    # In the dummy boilerplates, I had:
    # if (S_AWVALID && !S_AWREADY) S_AWREADY <= 1; else S_AWREADY <= 0;
    # Let's change it to:
    # if (S_AWVALID && !S_AWREADY) begin S_AWREADY <= 1; S_BID <= S_AWID; end else S_AWREADY <= 0;
    
    content = content.replace('if (S_AWVALID && !S_AWREADY) S_AWREADY <= 1; else S_AWREADY <= 0;',
                              'if (S_AWVALID && !S_AWREADY) begin S_AWREADY <= 1; S_BID <= S_AWID; end else S_AWREADY <= 0;')
    
    with open(file, 'w') as f:
        f.write(content)
