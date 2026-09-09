# Timing constraints for fpga_top_pipeline.
# The DE2-115 supplies a 50 MHz clock on clk_50mhz.  fpga_top_pipeline
# divides it by four with clk_div[1], which is the 12.5 MHz SoC clock.
# Both clocks must be constrained: the divider logic is timed at 50 MHz and
# the CPU/peripherals are timed at 12.5 MHz.

create_clock -name clk_50mhz -period 20.000 [get_ports {clk_50mhz}]
create_generated_clock -name clk_sys -source [get_ports {clk_50mhz}] -divide_by 4 [get_registers {clk_div[1]}]

derive_clock_uncertainty
