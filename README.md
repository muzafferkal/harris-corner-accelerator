# VGA Harris corner accelerator

This project is the worked end-to-end companion to the sibling
`build-custom-accelerators` Codex skill. It implements a custom accelerator for
one tightly packed 640x480, 8-bit monochrome image: the exact C++ reference
function, a scheduled cycle model and SystemC adapter, generated SystemVerilog,
a RISC-V-oriented MMIO/DMA runtime, Verilator integration, and routed ASAP7
evidence for the subpixel actor. It is a research prototype, not generic HLS,
production SoC IP, or full-accelerator tapeout collateral.

For a published bundle, run `sha256sum -c MANIFEST.sha256` from this directory
before using retained evidence or generated sources. A passing manifest checks
distributed bytes; it does not by itself prove semantic correctness or that a
retained test report was produced from the current sources.

The selected partition offloads the complete dense region—Sobel, structure
tensor, Harris response, non-maximum suppression, subpixel interpolation, and
point-list DMA. The CPU retains buffer allocation, cache maintenance, command
submission, completion handling, and recovery. This keeps intermediate
gradient and response maps local: the accelerator boundary is one 307,200-byte
input image, a small command, and four bytes per reported point plus the final
16-bit count.

## Exact numerical and output contract

The implementation uses one deliberately fixed Harris variant:

1. Standard signed 3x3 Sobel derivatives.
2. Unweighted 3x3 sums of `Ix*Ix`, `Iy*Iy`, and `Ix*Iy`.
3. `R = det(M) - ((41*trace(M)*trace(M) + 512) >> 10)`.
4. Strict `R > threshold`, followed by 5x5 NMS. Equal plateaus select the
   earliest point in raster order.
5. Independent one-dimensional parabolic x/y interpolation, clamped to
   +/-0.5 pixel. The implementation keeps one guard fractional bit internally
   and rounds once at serialization.

Every external coordinate is a 16-bit unsigned **UQ10.6** word. Decode it as
`raw / 64`; its resolution is 1/64 pixel. Valid integer centers are x=4..635
and y=4..475. The deterministic NMS separation proof bounds a frame to 33,338
points, which fits the 16-bit count.

The stable software ABI is:

```cpp
struct alignas(8) HarrisOutput {
  uint16_t count;
  uint16_t xy[2 * 33338]; // x0, y0, x1, y1, ... in UQ10.6
};
```

`harris_corner_detect_vga(input, &output)` writes every point before the final
`output.count` store. A convenience overload returns `HarrisOutput` by value.
The precise contract is in `include/harris_reference.h`,
`include/harris_types.h`, and `contract/numerics.md`.

## Hardware organization

The scan actor accepts one pixel per unstalled clock (II=1) and has 20 scheduled
arithmetic/control stages after the required four-row/four-column spatial
lookahead. Rotating row stores retain pixels, tensor products, and Harris
responses. A 256-entry candidate FIFO decouples that actor from two parallel
iterative subpixel dividers. The subpixel schedule has no-stall latency 7 and
acceptance interval II=7. The architecture allocates 78 KiB after ASAP7
SRAM-macro rounding; 42,672 bytes are logical scan-row data.

`generated/rtl/harris_accel_top.sv` joins the compute core and autonomous DMA
shell. The shell exposes 32-bit little-endian MMIO, a completion interrupt, and
bus-neutral 64-bit read/write ready-valid channels. This reference shell is
intentionally simple: it uses single beats and permits only one read and one
write transaction outstanding.

The output count is a commit record. Point stores never enable bytes 0..1. The
DMA engine waits for every payload response, issues a separate `strb=0x03`
count store, waits for its response, and only then asserts DONE/IRQ. Abort and
errors detected before commit suppress that count request and drain accepted
traffic before publishing quiescence. Once the final count request is accepted,
it cannot be retracted; software consumes count only after successful DONE
without ERROR and after observing DMA quiescence.

## Make and use the EDA Docker image

The clean image recipe lives in the sibling `build-custom-accelerators`
project. Build it from that source rather than from an opaque local image:

```sh
SKILL_DIR="$HOME/projects/build-custom-accelerators"
HARRIS_DIR="$HOME/projects/harris-corner-accelerator"

cd "$SKILL_DIR"
sha256sum -c MANIFEST.sha256
docker build --platform linux/amd64 \
  --build-arg DEV_UID="$(id -u)" \
  --build-arg DEV_GID="$(id -g)" \
  --tag build-custom-accelerators-eda:2026.08 \
  docker

docker run --rm --network none --platform linux/amd64 \
  build-custom-accelerators-eda:2026.08 \
  accelerator-toolchain-selfcheck
```

The build needs network access to download the digest- and hash-constrained
inputs. Regression runs can and should use `--network none`. Do not use
`trika-loop:1` as a base or runtime environment: this project is intentionally
isolated from that development image.

The 2026-08-11 validated image had ID
`sha256:d28c946f6594096e285990b760cf4bdf455e36ffdb74fafe566f529553fb4dd8`.
That is evidence for that build, not a promised ID for every rebuild: Ubuntu
apt packages are not snapshot-pinned. Record the image actually used in each
new run manifest:

```sh
docker image inspect build-custom-accelerators-eda:2026.08 \
  --format '{{.Id}}'
```

Mount the Harris project read/write and the skill plus ASAP7 collateral
read-only:

```sh
docker run --rm --network none --platform linux/amd64 \
  --user "$(id -u):$(id -g)" \
  --env HOME=/tmp \
  --env CCACHE_DIR=/work/project/.ccache \
  --volume "$HARRIS_DIR:/work/project" \
  --volume "$SKILL_DIR:/opt/build-custom-accelerators:ro" \
  --volume "$SKILL_DIR/collateral:/opt/accelerator-collateral:ro" \
  --workdir /work/project \
  build-custom-accelerators-eda:2026.08 bash
```

The image contains C/C++, SystemC, Verilator, Verible, Yosys, slang,
SymbiYosys/formal solvers, and RISC-V cross-compilers. The pinned OpenROAD Flow
Scripts image and physical-flow usage are documented in
`../build-custom-accelerators/references/container-toolchain.md` and this
project's `flow/orfs/README.md`.

## Build and use

Build the C++ reference and available model tests:

```sh
cd "$HOME/projects/harris-corner-accelerator"
cmake -S . -B build-local -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build build-local -j2
ctest --test-dir build-local --output-on-failure
./build-local/harris_demo input-640x480.pgm
```

The demo accepts binary PGM (`P5`, 640x480, maximum value 255) and prints the
line `count N`, followed by one decoded decimal `x y` pair per line. SystemC
targets are included only when `pkg-config systemc` is available; use
`ctest --test-dir build-local -N` to see which tests the host configured.

The stable pointer API can be called directly:

```cpp
#include "harris_reference.h"

harris::HarrisOutput output{};
harris::HarrisConfig config{};
config.response_threshold = 8'000'000'000LL;

const harris::HarrisStatus status =
    harris::harris_corner_detect_vga(input_vga_u8, &output, config);
if (status == harris::HarrisStatus::kOk) {
  for (std::uint16_t i = 0; i < output.count; ++i) {
    const double x = output.xy[2U * i] / 64.0;
    const double y = output.xy[2U * i + 1U] / 64.0;
    // Consume (x, y).
  }
}
```

`input_vga_u8` must address exactly 307,200 readable bytes and must not overlap
`output`. Payload words precede the count store only on a successful pointer-
form call; always check `HarrisStatus` before consuming the result.

Check project-owned generated files and IR/domain/composition contracts with
the validators from the sibling skill directory:

```sh
python3 tools/generate.py --check
python3 ../build-custom-accelerators/scripts/validate_schedule.py ir/harris-scan.schedule.json
python3 ../build-custom-accelerators/scripts/validate_schedule.py ir/harris-subpixel-uq10p6.schedule.json
python3 ../build-custom-accelerators/scripts/validate_composition.py ir/harris-composition.json
python3 ../build-custom-accelerators/scripts/validate_domain_contract.py contract/domain.json
```

Run `python3 tools/generate.py` to regenerate, or add `--check` for a read-only
freshness check. It is a Harris-specific exact-snapshot backend, not a generic
C++ HLS compiler. It hashes the complete reviewed actor schedules, composition,
domain, and MMIO/DMA interface and fails closed if any changes without a paired
template/backend update. It emits both SystemC and SystemVerilog provenance and
keeps the formal FIFO source synchronized with the generated RTL.

Run the RTL, DMA, and integrated regressions in the clean EDA image:

```sh
make -C verify/verilator test
make -C verify/dma test
make -C verify/e2e test
```

The test entry points cover different boundaries:

| Command | Scope |
|---|---|
| CMake plus CTest | C++ reference, cycle model, generated freshness, and conditional SystemC |
| `make -C verify/verilator test` | RTL lint, 504 subpixel vectors/timing checks, and four full-VGA compute comparisons |
| `make -C verify/dma test` | DMA-shell protocol, fake-MMIO C runtime, and strict C/C++ ABI headers |
| `make -C verify/e2e test` | CPU MMIO, runtime, RTL compute, DMA memory model, full-VGA comparison, and abort/drain |
| The two `sby` commands below | Bounded local FIFO safety/order and reachability |

The current end-to-end harness is designed to compare every UQ10.6 point with
the C++ golden result and synchronize ABORT to a genuinely delayed read
response. That hardened harness has not yet been executed for the current
snapshot; the evidence boundary below distinguishes it from the retained run.

A complete non-interactive container run is:

```sh
SKILL_DIR="$HOME/projects/build-custom-accelerators"
HARRIS_DIR="$HOME/projects/harris-corner-accelerator"

docker run --rm --network none --platform linux/amd64 \
  --user "$(id -u):$(id -g)" \
  --env HOME=/tmp \
  --env CCACHE_DIR=/work/project/.ccache \
  --volume "$HARRIS_DIR:/work/project" \
  --volume "$SKILL_DIR:/opt/build-custom-accelerators:ro" \
  --volume "$SKILL_DIR/collateral:/opt/accelerator-collateral:ro" \
  --workdir /work/project \
  build-custom-accelerators-eda:2026.08 bash -lc '
    set -eu
    sha256sum -c MANIFEST.sha256
    python3 tools/generate.py --check
    python3 /opt/build-custom-accelerators/scripts/validate_schedule.py ir/harris-scan.schedule.json
    python3 /opt/build-custom-accelerators/scripts/validate_schedule.py ir/harris-subpixel-uq10p6.schedule.json
    python3 /opt/build-custom-accelerators/scripts/validate_composition.py ir/harris-composition.json
    python3 /opt/build-custom-accelerators/scripts/validate_domain_contract.py contract/domain.json
    cmake -S . -B build-container -G Ninja -DCMAKE_BUILD_TYPE=Debug
    cmake --build build-container -j2
    ctest --test-dir build-container --output-on-failure
    make -C verify/verilator test
    make -C verify/dma test
    make -C verify/e2e test
    sby -f formal/fifo_prove.sby
    sby -f formal/fifo_cover.sby
  '
```

The bind mount writes `build-container`, Verilator products, formal work
directories, and `.ccache` into this project. They are disposable build
artifacts and are intentionally excluded from the published manifest.

The bounded FIFO proof can be rerun with:

```sh
sby -f formal/fifo_prove.sby
sby -f formal/fifo_cover.sby
```

## Evidence status

See `reports/verification-summary.json` for machine-readable hashes and status.
The important evidence boundary is:

- Current generated-file freshness and the scan, subpixel, composition, and
  fixed-point/spatial validators pass. These are structural checks; no current-
  hash C++, SystemC, RTL, DMA, end-to-end, or formal executable regression has
  been run.
- Reference, cycle/SystemC, Verilator compute, DMA/runtime, and integrated VGA
  tests passed during development. The retained integrated report records an
  exact 8/8-point match, count-last ordering, quiescence, and IRQ completion.
  Its fixed-progress abort did not establish that a delayed response was
  outstanding, so it is not proof of that directed race.
- The final 16-bit command-ID propagation/rejection, schedule metadata,
  pre-edge SystemC reset/start semantics, commit-abort handling, terminal
  DMA-race hardening, command-scoped backend reset, error-aware completion
  collection, and delayed-read abort harness were made after the retained
  executable regressions.
  The available container execution quota was exhausted before those exact
  current hashes could be rerun. Therefore the report is kept as a prior
  development pass, not mislabeled as verification of the current snapshot.
- A 16-step bounded model check of the WIDTH=8, DEPTH=4 local FIFO safety/order
  properties passed for the exact older hash in
  `reports/formal/formal-summary.txt`. It is neither an unbounded/liveness proof
  nor full-accelerator equivalence. The current source differs by banners and
  parameter-domain guards and has not been rerun.
- The candidate's `9.2995x` speedup and energy gain in
  `analysis/ranking.json` are **modeled**, not measured accelerator results.
  The measured CPU anchor is 3345.59 us/frame median on the recorded host.

Three manifests answer different questions: top-level `MANIFEST.sha256` checks
distributed bytes; `reports/verification-summary.json` binds current structural
hashes and qualifies prior executable evidence; and
`reports/physical/run-manifest.json` binds exact route inputs, tool image,
constraints, artifacts, and results. A new run needs a new manifest—do not
combine source and reports from different snapshots.

## Physical evidence

`reports/physical` contains a routed OpenROAD-flow-scripts ASAP7 result for
`harris_subpixel_core` at a 1000 ps target, using RVT FF Liberty files and
extracted parasitics. It reports +243.124 ps setup slack, +4.7284 ps hold slack,
zero setup/hold/electrical violations, and zero detailed-routing DRC
violations. The reported 1.67282 mW is vectorless power and must not be treated
as workload-measured energy.

The exact two generated SystemVerilog inputs used by that route are archived in
`reports/physical/route-input`. Textual diffs bind them to the current generated
files: the subpixel module differs only in provenance banners, while the package
also adds one non-functional width metadata constant.

This is deliberately **not** physical closure of the full accelerator. The
scan actor still uses behavioral row arrays in simulation and needs concrete
SRAM wrapper, Liberty, LEF, and timing integration. The routed result is one
ASAP7 research corner, not multi-corner foundry signoff. Details and artifact
hashes are in `reports/physical/README.md` and
`reports/physical/run-manifest.json`.

To run the current project configuration in the exact retained ORFS image:

```sh
cd "$HOME/projects/harris-corner-accelerator"
docker run --rm --network none --platform linux/amd64 \
  --volume "$PWD:/work" --workdir /work \
  openroad/orfs:latest@sha256:d954fb38c8e199e93e6b0d2d7e2b4f13ad5d38b26c15d1fcc8c06cc9684c3f30 \
  make -C /OpenROAD-flow-scripts/flow \
    DESIGN_CONFIG=/work/flow/orfs/config.mk \
    WORK_HOME=/work/flow/orfs/work \
    FLOW_VARIANT=uq10p6_ii7_guardband
```

That configuration uses current generated RTL. Reproducing the retained route
requires overriding its two `VERILOG_FILES` with the archived files under
`reports/physical/route-input`; see `reports/physical/README.md`. Preserve a
new output directory and run manifest rather than overwriting retained evidence.

## RISC-V/SoC integration boundary

The C runtime programs pointer values directly as DMA addresses. That is valid
only for bare-metal or identity-mapped systems. A production RISC-V integration
must add its AXI or TileLink adapter, pin/map buffers through the OS/IOMMU,
program device-visible IOVAs, and provide coherent mappings or explicit cache
clean/invalidate operations with acquire/release fences. The generic RTL does
not implement address translation, cache coherence, or burst coalescing.

## Reuse the skill for a new accelerator

This repository is a worked example, not a generic template generator. Its
`tools/generate.py` backend is deliberately locked to the complete Harris
schedule, domain, composition, and interface snapshots; changing any one of
them fails closed. Reuse the contract structure, actor/FIFO pattern, tests, and
DMA protocol, but derive new arithmetic, schedules, storage, and templates for
another kernel. In particular, do not carry over the Harris hashes, VGA
geometry, UQ10.6 format, threshold, FIFO depth, II/latency, single-beat DMA, or
ASAP7/1 GHz assumptions without deriving them for the new workload.

Make the sibling skill visible to Codex once for all local repositories:

```sh
mkdir -p "$HOME/.agents/skills"
ln -s "$HOME/projects/build-custom-accelerators" \
  "$HOME/.agents/skills/build-custom-accelerators"
```

Do not overwrite an existing path. A repository-local symlink under
`.agents/skills/build-custom-accelerators` is also supported. Then invoke the
skill explicitly in Codex CLI or the IDE extension, for example:

```text
$build-custom-accelerators analyze src/my_kernel.cpp using the representative
benchmark in tests/data. Discover and rank legal regions, partition the chosen
region behind RISC-V MMIO plus autonomous DMA, freeze numerical and buffer-
lifetime contracts, and implement hash-bound SystemC/SystemVerilog with
Verilator differential tests. Treat timing as closed only with routed,
parasitic-aware evidence.
```

Supply the kernel entry point, representative data, CPU/accelerator transport,
clock and process corner, local-memory/area/power limits, numerical tolerance,
and DMA/cache/IOMMU assumptions. The full invocation and phase guide is in
`../build-custom-accelerators/README.md`; Codex's discovery rules are in the
official [Build skills](https://learn.chatgpt.com/docs/build-skills)
documentation.

For a new project, preserve the C/C++ golden implementation and software
fallback; measure/profile and label models separately; freeze numerical,
spatial, MMIO, DMA-lifetime, and recovery contracts; create one schedule per
actor plus a multirate composition; validate and hash those contracts; provide
a project-owned backend that emits both SystemC and SystemVerilog; then test the
model, RTL, DMA wrapper, full CPU path, and bounded properties before physical
iteration. Publish exact inputs, image/collateral IDs, workloads, reports, and
scope limits in a fresh run manifest. The sibling skill's `assets/*.example.json`
files are schema starting points, and `references/workflow.md` defines the
phase gates.

## Repository map

- `analysis/`: region graph, measured CPU anchor, modeled candidate ranking.
- `contract/`: numerical, spatial, MMIO, DMA lifetime, and architecture contracts.
- `include/`, `src/`: exact C++ reference and public ABI.
- `runtime/`: C driver and Verilator host/DMA backend.
- `ir/`: scheduled actors and composition contract.
- `generated/`: generated SystemC adapters/metadata and SystemVerilog.
- `tools/templates/rtl/`: authoritative functional RTL templates.
- `tests/`, `verify/`, `formal/`: model, differential, protocol, ABI, and formal checks.
- `flow/`: Yosys/OpenSTA screening and routed ORFS configuration.
- `reports/`: retained synthesis, timing, verification, formal, and physical evidence.
