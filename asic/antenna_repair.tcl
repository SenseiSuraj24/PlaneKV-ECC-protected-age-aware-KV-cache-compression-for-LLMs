# POST_DETAIL_ROUTE hook: antenna repair done only at global route leaves violations after detailed routing.
# Insert diodes and reroute until clean. Uses $all_args from ORFS detail_route.tcl.
for {set i 1} {$i <= 6} {incr i} {
    set n [check_antennas]
    puts "antenna repair pass $i: $n violating net(s)"
    if {$n == 0} break
    repair_antennas
    check_placement
    detailed_route {*}$all_args
}
