# Routed ASAP7 subpixel evidence

This directory contains the compact retained output of the
`uq10p6_ii7_guardband` OpenROAD-flow-scripts run. Its top is
`harris_subpixel_core`, the independently scheduled two-axis interpolation and
UQ10.6 serialization actor. The run includes Yosys synthesis, floorplanning,
placement, CTS, detailed routing, parasitic extraction, and post-route timing.

This result does **not** close the full Harris accelerator. The scan actor's
behavioral row arrays and candidate memory still require selected SRAM wrappers
with matching Liberty, LEF, Verilog, latency, and banking. No macros are present
in the routed subpixel block.

## Result

| Item | Retained result |
|---|---:|
| Platform / Liberty | ASAP7 / RVT FF |
| Supply used by report | 0.77 V |
| Core clock target | 1000 ps (1 GHz) |
| Worst setup slack | +243.124 ps |
| Setup TNS | 0 ps |
| Worst hold slack | +4.7284 ps |
| Hold TNS | 0 ps |
| Setup/hold/electrical violation counts | 0 / 0 / 0 |
| Detailed-route DRC violations | 0 |
| Core-clock minimum period | 756.88 ps |
| Core-clock reported fmax | 1.32122 GHz |
| Standard cells | 3,519 |
| Sequential cells | 321 |
| Macros | 0 |
| Die area | 1,229.34 um^2 |
| Placed standard-cell area | 387.289 um^2 |
| Instance utilization | 40.5939% |
| Vectorless total power | 1.67282 mW |

The power split is 1.14131 mW internal, 0.531236 mW switching, and
0.000269914 mW leakage. These are vectorless estimates from this routed block;
they are not workload-measured power or energy. The ORFS metrics record 13 flow
warnings and zero flow errors; passing timing/DRV/DRC counts do not mean the
research flow is foundry signoff.

The dedicated input SDC uses the ORFS ASAP7 platform units (ps and fF): a
1000 ps physical clock, 50 ps uncertainty, 20 ps transition, a virtual I/O
clock, separate 200 ps maximum and 100 ps minimum boundary delays, and 5 fF
output loads. The configuration enables a 5 ps hold-slack margin plus 10% slew
and capacitance repair margins.

## Exact input binding

The two exact generated sources consumed by the successful route are archived:

- `route-input/harris_subpixel_core.sv`, SHA-256
  `d8152cd476e19790601c5f9771d90d545bb85d2d87ca2de2135c78880524784b`.
- `route-input/harris_candidate_pkg.sv`, SHA-256
  `5c65dc25bfd531195c73da6fe220f8b252df3469464d73458aa5f4d1e46e8ff8`.

`route-input/current-subpixel.diff` and `route-input/current-package.diff`
compare those exact files with the current generated snapshot. The former shows
only generator-version and provenance-banner changes. The latter shows those
banner changes plus the added `CANDIDATE_MEANINGFUL_BITS = 253` metadata
constant; no executable package field position changed. The current files were
emitted by `harris-generator/3`. This is a textual binding, not a gate-level
equivalence proof or a rerun of the physical flow.

The route-time banners identify canonical scan, subpixel, composition, and
domain hashes `42bba06d...`, `b2903ee2...`, `6ce762d7...`, and `494a6154...`.
Current banners identify canonical scan, subpixel, composition, domain, and
interface hashes `abc5f6cd...`, `d4a7ce7d...`, `fef3d30f...`, `0934ab4c...`,
and `2377c006...`. They changed as contracts and provenance were tightened after
the route. The exact archived RTL—not the current banner hashes—is the physical
run input authority.

## Files

- `harris_subpixel_asap7_1ghz_metrics.json`: final ORFS metrics.
- `harris_subpixel_asap7_1ghz.rpt`: extracted-RC timing report.
- `harris_subpixel_asap7_1ghz_drc.rpt`: detailed-route DRC output. The retained
  file is empty because no violation was emitted.
- `harris_subpixel_asap7_1ghz.def`: final DEF.
- `harris_subpixel_asap7_1ghz.gds`: merged GDS.
- `harris_subpixel_asap7_1ghz.odb`: final OpenDB database.
- `harris_subpixel_asap7_1ghz.sdc`: final canonicalized SDC.
- `harris_subpixel_asap7_1ghz.spef`: extracted parasitics.
- `harris_subpixel_asap7_1ghz.v`: final placed-and-routed gate netlist.
- `run-manifest.json`: tool identifier, constraints, exact inputs, results, and
  SHA-256 hashes for all retained artifacts.

## Reproduce

Use the immutable ORFS image ID from the manifest:

```sh
docker run --rm -v "$PWD:/work" -w /work \
  sha256:d954fb38c8e199e93e6b0d2d7e2b4f13ad5d38b26c15d1fcc8c06cc9684c3f30 \
  make -C /OpenROAD-flow-scripts/flow \
    DESIGN_CONFIG=/work/flow/orfs/config.mk \
    WORK_HOME=/work/flow/orfs/work \
    FLOW_VARIANT=uq10p6_ii7_guardband
```

For byte-identical source reproduction, point the flow's two `VERILOG_FILES`
at the files under `reports/physical/route-input`. `flow/orfs/config.mk` points
at current generated files for future runs and should not be assumed to select
the archived inputs automatically.
