## STATUS (Dec 2026): UNTESTED TEMPLATE. These constraints target the ports of
## soc_top_pipeline directly (no board wrapper, no MMCM). The 100 MHz clock is
## far above anything the design has been shown to meet; add an MMCM/clock
## wizard wrapper (like rtl/fpga_top_pipeline.v does with the Cyclone IV ALTPLL)
## and set CLK_FREQ accordingly before using this file.
# ==============================================================================
# NeuralRV - Physical Constraint File (XDC)
# Target Board: Digilent Arty A7 100T (xc7a100tcsg324-1)
# ==============================================================================

# Clock signal
set_property -dict { PACKAGE_PIN E3    IOSTANDARD LVCMOS33 } [get_ports { clk }]; #IO_L12P_T1_MRCC_35 Sch=gclk[100]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports {clk}]; # 100MHz default, will divide internally if needed

# Reset (Button 0)
set_property -dict { PACKAGE_PIN C2    IOSTANDARD LVCMOS33 } [get_ports { rst_n }]; #IO_L16P_T2_35 Sch=ck_rst

# USB-UART Interface
set_property -dict { PACKAGE_PIN D10   IOSTANDARD LVCMOS33 } [get_ports { uart_tx }]; #IO_L19N_T3_VREF_16 Sch=uart_rxd_out
set_property -dict { PACKAGE_PIN A9    IOSTANDARD LVCMOS33 } [get_ports { uart_rx }]; #IO_L14N_T2_SRCC_16 Sch=uart_txd_in

# Basic GPIO LEDs (First 4 bits of GPIO out)
set_property -dict { PACKAGE_PIN H5    IOSTANDARD LVCMOS33 } [get_ports { gpio_out[0] }]; #IO_L24N_T3_35 Sch=led[4]
set_property -dict { PACKAGE_PIN J5    IOSTANDARD LVCMOS33 } [get_ports { gpio_out[1] }]; #IO_25_35 Sch=led[5]
set_property -dict { PACKAGE_PIN T9    IOSTANDARD LVCMOS33 } [get_ports { gpio_out[2] }]; #IO_L24P_T3_A01_D17_14 Sch=led[6]
set_property -dict { PACKAGE_PIN T10   IOSTANDARD LVCMOS33 } [get_ports { gpio_out[3] }]; #IO_L24N_T3_A00_D16_14 Sch=led[7]

# SDRAM (IS42S16200L-7TL on some carrier boards, or map to Arty's DDR3 via MIG if adapting)
# Note: Arty A7 uses DDR3. For true SDRAM, a generic wing-board is assumed here.
# If targeting onboard DDR3, the SDRAM controller needs to be replaced with Xilinx MIG!
# These are placeholder pins for a standard 3.3V SDRAM module on a PMOD/Shield.
# set_property -dict { PACKAGE_PIN G13   IOSTANDARD LVCMOS33 } [get_ports { sdram_clk }];
# ... (User must route SDRAM pins physically according to their shield)

# Configuration options, can be used for all designs
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property CONFIG_MODE SPIx4 [current_design]

set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]
