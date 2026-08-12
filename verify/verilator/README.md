# Verilator differential verification

Run `make test` in the clean EDA image. The subpixel actor test covers 504
directed/random vectors, exact seven-cycle latency, UQ10.6 rounding, command
tags, and output backpressure. The full-core test drives four complete VGA
frames with randomized input bubbles and output stalls and compares every
point against the C++ golden reference.

Build products remain under `verify/verilator/build` and are not source
collateral.
