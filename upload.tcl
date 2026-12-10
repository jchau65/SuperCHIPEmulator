source ./common.tcl

open_hw_manager
connect_hw_server -url TCP:spiraea:3121
set target [lindex [get_hw_targets] 0]

open_hw_target $target
set_property PROGRAM.FILE $outputModule/stream.bit [current_hw_device]
program_hw_devices [current_hw_device]
close_hw_target $target
