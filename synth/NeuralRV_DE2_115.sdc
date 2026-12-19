# =============================================================================
# NeuralRV_DE2_115.sdc -- timing constraints for fpga_top_pipeline on DE2-115
# (Quartus Prime 24.1 Lite, Cyclone IV E EP4CE115F29C7)
#
# Clock tree:  CLOCK_50 (clk_50mhz port) -> ALTPLL u_pll -> clk_sys = CLK_HZ
# The PLL output clock is created automatically by derive_pll_clocks, using
# the multiply/divide ratio that fpga_top_pipeline computes from CLK_HZ.
# =============================================================================

# 50 MHz board oscillator (PIN_Y2)
create_clock -name CLOCK_50 -period 20.000 [get_ports {clk_50mhz}]

# PLL output clock(s): u_pll|...|clk[0]
derive_pll_clocks -create_base_clocks
derive_clock_uncertainty

# -----------------------------------------------------------------------------
# Asynchronous inputs: each is re-timed by a 2/3-flop synchroniser inside the
# design, so the path from the pad to the first flop is not a timing path.
# -----------------------------------------------------------------------------
# KEY0 reset -> rst_sync (asynchronous assert, synchronous de-assert)
set_false_path -from [get_ports {btn_rst_n}]
# UART RX -> uart.v rx_s1/rx_s2 synchroniser
set_false_path -from [get_ports {uart_rxd}]
# Sensor / switch -> gpio.v two-stage input synchroniser
set_false_path -from [get_ports {sensor_in}]

# Reset synchroniser: its asynchronous clear comes from KEY0 AND pll_locked
# (pll_locked is not a register, so a -from on the PLL would match nothing).
# Cut every path *into* the synchroniser flops; their output (rst_n_sync) is
# then a normal synchronous signal that IS timed (recovery/removal) into the
# rest of the design.
set_false_path -to [get_registers {*u_rst_sys|sync_chain[*]}]

# -----------------------------------------------------------------------------
# Slow board outputs (LEDs, 7-segment, UART TX at 115200 baud): no external
# timing requirement. Cutting them keeps the I/O report clean; remove these if
# you ever drive a synchronous external device from these pins.
# -----------------------------------------------------------------------------
set_false_path -to [get_ports {led[*]}]
set_false_path -to [get_ports {HEX0[*] HEX1[*] HEX2[*] HEX3[*] HEX4[*] HEX5[*] HEX6[*] HEX7[*]}]
set_false_path -to [get_ports {uart_txd}]
