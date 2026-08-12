# Routed ASAP7 subpixel flow

This configuration closes the independently scheduled `harris_subpixel_core`
actor through synthesis, placement, CTS, detailed routing, and extracted-RC
timing in OpenROAD-flow-scripts.  It does not claim physical closure for the
full scan actor: that actor's rotating line stores still require a selected
SRAM compiler/macro integration for a concrete SoC.

ASAP7's ORFS platform uses picoseconds and femtofarads.  The dedicated SDC uses
`1000 ps` for the 1 GHz target; the standalone OpenSTA SDC uses `1 ns`.
The actor boundary is modeled against a virtual SoC clock with a 200 ps maximum
and 100 ps minimum input/output flight budget, avoiding fictitious hold paths
between an ideal package clock and the actor's post-CTS internal clock tree.

Run from the immutable ORFS image recorded in
`reports/physical/run-manifest.json`:

```sh
make -C /OpenROAD-flow-scripts/flow \
  DESIGN_CONFIG=/work/flow/orfs/config.mk \
  WORK_HOME=/work/flow/orfs/work
```
