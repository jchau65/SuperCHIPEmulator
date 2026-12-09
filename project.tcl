source ./common.tcl

file mkdir $outputDir
file mkdir $outputModule

# import *all* sources
read_verilog [ glob ./src/ps2_keypad.v ./src/audio.v ./src/seg7_debug.v ./src/framebuffer.v ./src/vga_sync.v ./src/video_out.v ./src/sd_bootloader.v ./src/clk_gen.v ./src/console_top.v ./src/cpu.sv ./src/cpu_alu.v ./src/cpu_bcd.sv ./src/cpu_font.v ./src/gfx_engine.v ./src/ram.v ./src/sd_controller.v ./src/spi_master.v ]
# read_verilog [ glob ./test/*.v ]
read_xdc ./constraints/nexys_a7_100t.xdc

# synthesis
synth_design -top $module -part xc7a100tcsg324-1
write_checkpoint -force $outputDir/post_synth

# post-synthesis summary
report_timing_summary -file $outputDir/post_synth_timing_summary.rpt
report_power -file $outputDir/post_synth_power.rpt

# otpimize and place
opt_design
place_design
phys_opt_design
write_checkpoint -force $outputDir/post_place

# post-place summary
report_timing_summary -file $outputDir/post_place_timing_summary.rpt

# route
route_design
write_checkpoint -force $outputDir/post_route

# post-route summary
report_timing_summary -file $outputDir/post_route_timing_summary.rpt
report_timing -sort_by group -max_paths 100 -path_type summary -file $outputDir/post_route_timing.rpt
report_clock_utilization -file $outputDir/clock_util.rpt
report_utilization -file $outputDir/post_route_util.rpt
report_power -file $outputDir/post_route_power.rpt
report_drc -file $outputDir/post_imp_drc.rpt

# write final outputs and synthesize bitstream
write_verilog -force $outputModule/impl_netlist.v
write_xdc -no_fixed_only -force $outputModule/impl.xdc
write_bitstream -force $outputModule/stream.bit
