# Multi-corner setup/hold re-analysis of a placed/routed database at any clock
# period (e.g. the 40 MHz fallback on the 50 MHz layout without re-hardening).
# env: ODB SDC PDK_ROOT [SPEF]  [PERIOD ns]  [RCX: spef corner files are nominal]
#   SPEF unset -> placement-estimated wire RC (estimate_parasitics -placement)
# Output: "CORNER <c> PERIOD <p>" followed by worst slack max / min lines
set lib $::env(PDK_ROOT)/sky130A/libs.ref/sky130_fd_sc_hd/lib
define_corners tt ss ff
read_liberty -corner tt $lib/sky130_fd_sc_hd__tt_025C_1v80.lib
read_liberty -corner ss $lib/sky130_fd_sc_hd__ss_100C_1v60.lib
read_liberty -corner ff $lib/sky130_fd_sc_hd__ff_n40C_1v95.lib
read_db $::env(ODB)
read_sdc $::env(SDC)
set period 20.0
if { [info exists ::env(PERIOD)] } {
    set period $::env(PERIOD)
    create_clock -name clk -period $period [get_ports clk]
    set_propagated_clock [get_clocks clk]
    set_clock_uncertainty 0.25 [get_clocks clk]
    set_clock_transition 0.15 [get_clocks clk]
    set_output_delay [expr 0.2 * $period] -clock [get_clocks clk] [all_outputs]
    set_input_delay  [expr 0.2 * $period] -clock [get_clocks clk] [delete_from_list [all_inputs] [get_ports clk]]
    set_false_path -from [get_ports rst_n]
    set_false_path -from [get_ports {ui_in[*]}]
    set_false_path -from [get_ports {uio_in[*]}]
    set_false_path -from [get_ports ena]
}
if { [info exists ::env(SPEF)] && $::env(SPEF) ne "" } {
    foreach c {tt ss ff} { read_spef -corner $c $::env(SPEF) }
    puts "RC: post-route SPEF $::env(SPEF)"
} else {
    set_wire_rc -signal -layer met2
    set_wire_rc -clock -layer met3
    estimate_parasitics -placement
    puts "RC: placement estimate"
}
foreach c {tt ss ff} {
    puts "CORNER $c PERIOD $period"
    report_checks -path_delay max -corner $c -format end -digits 3
    report_checks -path_delay min -corner $c -format end -digits 3
}
foreach c {tt ss} {
    puts "=== worst setup path, corner $c"
    report_checks -path_delay max -corner $c -fields {fanout} -digits 3
}
exit
