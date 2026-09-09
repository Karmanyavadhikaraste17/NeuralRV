# -----------------------------------------------------------------------
# Example Xilinx .xdc constraints for a Digilent Basys3 (Artix-7 35T)
# Adjust pin locations for your actual board/part.
# -----------------------------------------------------------------------

# 100 MHz system clock
set_property PACKAGE_PIN W5 [get_ports clk_100mhz]
set_property IOSTANDARD LVCMOS33 [get_ports clk_100mhz]
create_clock -period 10.000 -name sys_clk [get_ports clk_100mhz]

# Active-low reset button (btnC on Basys3, inverted in constraints if needed)
set_property PACKAGE_PIN U18 [get_ports btn_rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports btn_rst_n]

# LEDs (led[3:0] -> LD0..LD3)
set_property PACKAGE_PIN U16 [get_ports {led[0]}]
set_property PACKAGE_PIN E19 [get_ports {led[1]}]
set_property PACKAGE_PIN U19 [get_ports {led[2]}]
set_property PACKAGE_PIN V19 [get_ports {led[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {led[3]}]

# Sensor / switch input - wired here to SW0, replace with your sensor's
# digital output pin if using a real sensor module.
set_property PACKAGE_PIN V17 [get_ports sensor_in]
set_property IOSTANDARD LVCMOS33 [get_ports sensor_in]
