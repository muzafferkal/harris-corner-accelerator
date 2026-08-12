set_cmd_units -time ns -capacitance pF
create_clock -name core_clk -period 1.000 [get_ports clk]
set_clock_uncertainty 0.050 [get_clocks core_clk]
set_clock_transition 0.020 [get_clocks core_clk]
set_input_delay 0.050 -clock core_clk \
    [get_ports {rst_n clear candidate_valid candidate_data* point_ready}]
set_output_delay 0.050 -clock core_clk [all_outputs]
set_load 0.005 [all_outputs]
