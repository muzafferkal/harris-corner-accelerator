# ORFS ASAP7 uses ps and fF as its command units.  Keep this platform-specific
# SDC separate from the ns/pF standalone OpenSTA screen so ORFS does not
# canonicalize the intended nanosecond value as a picosecond value.
set clk_period 1000.0
set io_max_delay_ps 200.0
set io_min_delay_ps 100.0

create_clock -name core_clk -period $clk_period [get_ports clk]
create_clock -name io_clk -period $clk_period
set_clock_uncertainty 50.0 [get_clocks core_clk]
set_clock_transition 20.0 [get_clocks core_clk]

set io_inputs [get_ports {rst_n clear candidate_valid candidate_data* point_ready}]
set_input_delay -max $io_max_delay_ps -clock io_clk $io_inputs
set_input_delay -min $io_min_delay_ps -clock io_clk $io_inputs
set_output_delay -max $io_max_delay_ps -clock io_clk [all_outputs]
set_output_delay -min [expr -$io_min_delay_ps] -clock io_clk [all_outputs]
set_load 5.0 [all_outputs]
