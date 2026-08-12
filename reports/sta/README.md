# Timing evidence levels

`harris_subpixel_sta.log` is an early Liberty timing screen over a
technology-mapped but unplaced netlist. It failed the 1 ns target (reported
max WNS -4.26 ns and TNS -768.72 ns) and the script terminated before writing
`harris_subpixel_metrics.txt`, which is retained as an empty failed-run
artifact. This is legacy exploration evidence, not a closure claim and not an
input to the later pipeline result. The 1 ns clock, 50 ps
uncertainty/input/output delays, and 5 fF output load are explicit in
`flow/harris_subpixel.sdc`.

The corrected II=7 actor was subsequently routed and is documented separately
under `reports/physical`; that routed result is the timing authority for the
subpixel actor. Full-accelerator closure additionally requires scan-memory
macro coverage.
