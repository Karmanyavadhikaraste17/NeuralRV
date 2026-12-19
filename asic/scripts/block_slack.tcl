# Worst setup slack per RTL block (u_core / u_rq / u_conf / wrapper) on the
# final post-route database, for one liberty corner + matching SPEF.
# env: ODB LIB SPEF SDC
read_db $::env(ODB)
read_liberty $::env(LIB)
read_sdc $::env(SDC)
read_spef $::env(SPEF)
set worst [dict create]
foreach inst [get_cells *] {
    set ref [get_property $inst ref_name]
    if {![regexp {__(df|edf|sdf)} $ref]} { continue }
    set q [get_pins -quiet [get_name $inst]/Q]
    if {$q eq ""} { set q [get_pins -quiet [get_name $inst]/Q_N] }
    if {$q eq ""} { continue }
    set net [get_name [get_nets -of_objects $q]]
    if {[string match "u_core*" $net]} { set blk core } elseif {[string match "u_rq*" $net]} { set blk requant } elseif {[string match "u_conf*" $net]} { set blk confidence } else { set blk wrapper }
    set d [get_pins -quiet [get_name $inst]/D]
    if {$d eq ""} { continue }
    set s [get_property $d slack_max]
    if {$s eq "" || $s eq "INF"} { continue }
    if {![dict exists $worst $blk] || $s < [dict get $worst $blk]} { dict set worst $blk $s }
}
foreach k [lsort [dict keys $worst]] { puts "BLOCK_SLACK $k [dict get $worst $k]" }
exit
