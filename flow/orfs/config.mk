export PLATFORM = asap7

export DESIGN_NAME = harris_subpixel_core
export DESIGN_NICKNAME = harris_subpixel

# Keep the synthesizable source and its sole package together so Slang can
# resolve the packed candidate layout without a hand-maintained flattened copy.
export VERILOG_FILES = \
  /work/generated/rtl/harris_candidate_pkg.sv \
  /work/generated/rtl/harris_subpixel_core.sv
export SYNTH_HDL_FRONTEND = slang
export SDC_FILE = /work/flow/orfs/harris_subpixel_asap7.sdc

# The actor is intentionally small.  A loose floorplan leaves enough room for
# high-fanout repair and makes the routed result a timing test, not a density
# stress test.
export CORE_UTILIZATION = 35
export CORE_ASPECT_RATIO = 1
export CORE_MARGIN = 2
export PLACE_DENSITY = 0.45
export TNS_END_PERCENT = 100

# The first exact-II routed pass exposed two sub-picosecond hold misses and
# marginal slew after extraction.  Repair with explicit guard band so the final
# evidence is robustly on the passing side rather than numerically at zero.
export HOLD_SLACK_MARGIN = 5
export SLEW_MARGIN = 10
export CAP_MARGIN = 10

# Preserve timing-driven placement/repair and the full CTS/route/extraction
# sequence.  This file deliberately does not set any SKIP_* fast-flow knobs.
export REMOVE_ABC_BUFFERS = 0
export GPL_TIMING_DRIVEN = 1
export GPL_ROUTING_DRIVEN = 1
