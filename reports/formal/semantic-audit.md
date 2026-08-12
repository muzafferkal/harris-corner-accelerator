# Focused semantic and integration audit

Audited the project working snapshot without editing it. Line references below
identify the development snapshot inspected on 2026-08-12.

## Integration-top verdict

The integrated abort scheme in `generated/rtl/harris_accel_top.sv` is safe for
the stated single synchronous clock domain. `core_abort` remains asserted for
a full cycle. The core samples its synchronous low reset on the following
edge, which is also the earliest edge on which the shell can retire an abort.
The latched `core_abort_drained_q` keeps the acknowledgement high while any DMA
response drains. If traffic is already quiet, terminal status and the core
flush complete on the same edge.

The latch remaining high into IDLE is harmless in the fixed-VGA design. It is
cleared when the next `core_start` is sampled, while the count-commit path is
also gated by `bytes_read == 307200`, so the one-cycle start handoff cannot
commit an empty result. The existing assertions that `core_start_ready` is
high on START and no point is pending at `core_done` are appropriate. Revisit
this reasoning if a future design permits a zero-byte command or crosses clock
domains.

## Findings resolved during the audit

1. **SystemC actor timing and pre-edge handshake sampling.** The initial model
   published a divider result one edge early and recomputed input ready after
   mutating FIFO state. It now models a distinct round/publish edge, accepts a
   replacement candidate on that edge, snapshots FIFO-full and input-transfer
   decisions before mutations, and exposes edge pulses in its timing test. The
   full numerical/backpressure regression and focused timing test pass.

2. **SystemC transaction tag.** Candidate/divider/point state now carries the
   16-bit command ID and the generated adapter exposes `point_command_id`.

3. **Candidate width metadata.** Both schedules now say 253 meaningful bits
   with 256-bit storage, composition lists reserved bits 255:253, and the
   microarchitecture agrees with the generated layout.

4. **Command-ID width.** The ABI structs, shell configuration/completion state,
   core port, schedules, and composition now consistently use 16 bits. The
   32-bit MMIO aperture rejects strobed nonzero upper bytes and zero-extends
   readback; a directed test exercises the rejection. This resolves silent
   truncation. The unused top-level point-tag wire is acceptable because the
   core assertion checks every point tag against its command and only one
   command can be active.

5. **Scan stability assertion.** The scan actor now uses an explicit
   prior-cycle stalled flag and saved payload, avoiding first-publication
   sampling ambiguity.

6. **FIFO parameter domain.** It now guards the pointer width and rejects
   depths below two or non-powers-of-two at elaboration.

## Remaining limitation

1. **Full-core ASIC closure still requires explicit SRAM wrappers.** The scan
   RTL uses behavioral row arrays and the candidate FIFO uses a behavioral
   memory. The microarchitecture correctly says these are simulation-only and
   require ASAP7 macro wrappers (`contract/microarchitecture.md:97-100`). Any
   timing/physical result for only the subpixel actor must not be presented as
   closure of the complete accelerator.

The interpolation prose finding from the inspected snapshot was subsequently
resolved: the contract now states `D=a+b`, the internal-Q7 serialization
factor, and measured latency/II of seven edges.

## Verified schedule point

The current generated subpixel RTL and its focused Verilator test now agree on
accepted-candidate-to-visible-result latency 7 and acceptance spacing II 7.
The isolated timing repair makes the C++/SystemC actor model use the same edge
semantics; its sanitizer-backed focused test passes.
