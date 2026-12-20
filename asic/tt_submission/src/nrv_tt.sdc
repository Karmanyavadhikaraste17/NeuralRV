# =============================================================================
# nrv_tt.sdc - project SDC for tt_um_neuralrv_vmm (Tiny Tapeout, LibreLane 3)
# = LibreLane's scripts/base.sdc (clock, I/O delay, driving cell, load,
#   uncertainty, derate, propagated clock) + false paths for inputs that are
#   asynchronous to clk or only sampled under a slow handshake:
#   * rst_n      : async assert, 2-FF synchronised de-assert inside the design
#                  (removes the false removal/recovery checks from the port)
#   * uio_in[*]  : WR/RD strobes and ELVL[1:0] go through 2-FF synchronisers
#   * ui_in[*]   : registered every cycle, but only consumed >= 2 cycles after
#                  the synchronised WR edge; the host holds it stable while WR
#                  is high (protocol: WR high >= 2 clk, low >= 2 clk)
#   * ena        : unused
# Outputs keep the default output delay (IO_DELAY_CONSTRAINT % of the period).
# =============================================================================
set clock_port [lindex $::env(CLOCK_PORT) 0]
create_clock [get_ports $clock_port] -name $clock_port -period $::env(CLOCK_PERIOD)

set input_delay_value  [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
set output_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
puts "\[INFO] nrv_tt.sdc: period $::env(CLOCK_PERIOD) ns, I/O delay $input_delay_value ns"

set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
if { [info exists ::env(MAX_TRANSITION_CONSTRAINT)] } {
    set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design]
}
if { [info exists ::env(MAX_CAPACITANCE_CONSTRAINT)] } {
    set_max_capacitance $::env(MAX_CAPACITANCE_CONSTRAINT) [current_design]
}

set clk_input [get_ports $clock_port]
set clk_indx [lsearch [all_inputs] $clk_input]
set all_inputs_wo_clk [lreplace [all_inputs] $clk_indx $clk_indx ""]
set clocks [get_clocks $clock_port]

set_input_delay  $input_delay_value  -clock $clocks $all_inputs_wo_clk
set_output_delay $output_delay_value -clock $clocks [all_outputs]

if { ![info exists ::env(SYNTH_CLK_DRIVING_CELL)] } {
    set ::env(SYNTH_CLK_DRIVING_CELL) $::env(SYNTH_DRIVING_CELL)
}
set_driving_cell \
    -lib_cell [lindex [split $::env(SYNTH_DRIVING_CELL) "/"] 0] \
    -pin [lindex [split $::env(SYNTH_DRIVING_CELL) "/"] 1] \
    $all_inputs_wo_clk
set_driving_cell \
    -lib_cell [lindex [split $::env(SYNTH_CLK_DRIVING_CELL) "/"] 0] \
    -pin [lindex [split $::env(SYNTH_CLK_DRIVING_CELL) "/"] 1] \
    $clk_input

set cap_load [expr $::env(OUTPUT_CAP_LOAD) / 1000.0]
set_load $cap_load [all_outputs]

set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) $clocks
set_clock_transition  $::env(CLOCK_TRANSITION_CONSTRAINT) $clocks
set_timing_derate -early [expr 1-[expr $::env(TIME_DERATING_CONSTRAINT) / 100.0]]
set_timing_derate -late  [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100.0]]

# ---- NeuralRV: asynchronous / handshake-protected inputs -------------------
set_false_path -from [get_ports rst_n]
set_false_path -from [get_ports {ui_in[*]}]
set_false_path -from [get_ports {uio_in[*]}]
set_false_path -from [get_ports ena]

if { [info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS) } {
    unset_propagated_clock [all_clocks]
} else {
    set_propagated_clock [all_clocks]
}
