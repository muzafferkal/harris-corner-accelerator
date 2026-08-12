set project /work
set libroot /asap7/lib

foreach lib [list \
  asap7sc7p5t_AO_RVT_TT_nldm_211120.lib \
  asap7sc7p5t_INVBUF_RVT_TT_nldm_220122.lib \
  asap7sc7p5t_OA_RVT_TT_nldm_211120.lib \
  asap7sc7p5t_SEQ_RVT_TT_nldm_220123.lib \
  asap7sc7p5t_SIMPLE_RVT_TT_nldm_211120.lib] {
  read_liberty $libroot/$lib
}
read_verilog $project/reports/synth/harris_subpixel_mapped.v
link_design harris_subpixel_core
read_sdc $project/flow/harris_subpixel.sdc

check_setup -verbose
report_checks -path_delay max -group_count 10 -endpoint_count 2 \
    -fields {slew cap input_pins nets fanout} -digits 4
report_checks -path_delay min -group_count 10 -endpoint_count 2 \
    -fields {slew cap input_pins nets fanout} -digits 4
report_worst_slack -max
report_worst_slack -min
report_tns

set metrics [open $project/reports/sta/harris_subpixel_metrics.txt w]
puts $metrics "evidence=mapped-screen"
puts $metrics "corner=ASAP7_RVT_TT_0P70V_25C"
puts $metrics "period_ns=1.000"
puts $metrics "clock_uncertainty_ns=0.050"
puts $metrics "wns_setup_ns=[sta::worst_slack -max]"
puts $metrics "tns_setup_ns=[sta::total_negative_slack -max]"
puts $metrics "wns_hold_ns=[sta::worst_slack -min]"
puts $metrics "max_slew_violations=[sta::max_slew_violation_count]"
puts $metrics "max_cap_violations=[sta::max_capacitance_violation_count]"
puts $metrics "max_fanout_violations=[sta::max_fanout_violation_count]"
close $metrics
