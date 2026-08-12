# VGA Harris accelerator architecture

This is a concrete hardware contract for a fixed 640 by 480, unsigned 8-bit
input image.  It deliberately specifies the arithmetic and stream behavior so
that the C++ golden model, SystemC cycle model, and SystemVerilog RTL cannot
silently choose different Harris variants.

## Coordinate format

Every external coordinate is unsigned 16-bit **UQ10.6**, with range 0 through
1023.984375 and 1/64-pixel resolution. `COORD_FRAC_BITS` is fixed to 6 in the
production ABI, generated models, RTL, DMA point records, and software headers.

## Exact algorithm

Use raster coordinates with the top-left pixel at `(0,0)`.

1. Apply the standard 3 by 3 Sobel kernels.  `Gx` is positive toward the
   right and `Gy` is positive downward.
2. Form `Gx*Gx`, `Gy*Gy`, and `Gx*Gy`, then sum each over a 3 by 3 box window.
3. Compute

   ```text
   trace = Sxx + Syy
   det   = Sxx*Syy - Sxy*Sxy
   R     = det - ((41*trace*trace + 512) >> 10)
   ```

   Thus `k` is exactly 41/1024, and its multiply/rounding is part of the ABI.
4. Retain `R > threshold` if it wins a 5 by 5 response window.  For a
   deterministic plateau policy, require `Rcenter > Rneighbor` for the 12
   raster-earlier neighbors and `Rcenter >= Rneighbor` for the 12
   raster-later neighbors.  This selects the earliest element of a tied local
   plateau and guarantees that any two winners have Chebyshev distance at
   least three.
5. Refine each coordinate independently from the immediate response samples.
   Define, for x, `a = R0-Rleft` and `b = R0-Rright`.  Then

   ```text
   delta_x = (a-b) / (2*(a+b))
   ```

   and use the analogous up/down expression for y.  The NMS rule proves
   `a > 0`, `b >= 0`, a nonzero denominator, and `abs(delta) <= 0.5`.
   Convert the magnitude to Q0.F with round-to-nearest, ties away from zero,
   add it to `coordinate << F`, and assert the result fits 16 bits.

Sobel is valid at x=1..638/y=1..478, the tensor response at
x=2..637/y=2..477, and NMS/subpixel output at x=4..635/y=4..475.  The compact
stream dimensions are consequently:

```text
640x480 pixels -> 638x478 gradients -> 636x476 responses
                -> 632x472 NMS center decisions
```

The decision for `(x,y)` needs the input through `(x+4,y+4)`.  No implicit
zero padding is used.

## Width proof

| Value | Exact bound | RTL type |
|---|---:|---:|
| pixel difference | -255..255 | signed 9 |
| Sobel Gx/Gy | -1020..1020 | signed 11 |
| Gx squared, Gy squared | 0..1,040,400 | unsigned 20 |
| Gx*Gy | -1,040,400..1,040,400 | signed 21 |
| Sxx, Syy | 0..9,363,600 | unsigned 24 |
| Sxy | -9,363,600..9,363,600 | signed 25 |
| trace | 0..18,727,200 | unsigned 25 |
| each widened 25x25 product | full bit-vector range | unsigned 50 |
| det subtraction | full difference of two u50 values | signed 51 |
| `41*trace^2` | full constrained range | unsigned 56 |
| stored R | det minus rounded k term | signed 52, sign-extended to 64 in SRAM |
| `R0-Rneighbor` after NMS | positive semantic range | unsigned 52 |
| `a+b` (the stored divider denominator) | positive semantic range | unsigned 54 |

The C++ golden model should use `int64_t`/`uint64_t` for these operations and
should never rely on signed overflow.  SystemVerilog must use explicit signed
casts and extensions at every multiply and subtraction; implicit expression
sizing is not acceptable here.

## Line stores and SRAM mapping

The row stores use rotating physical banks.  During a row, one single-port
bank is write-only and all preceding row banks are read-only, so no macro sees
a same-cycle read and write.  A registered barrel permutation maps physical
bank outputs into age order.  Column and row counters change only on an
accepted stream token.

| Store | Logical geometry | Payload | Logical bytes | ASAP7 implementation |
|---|---:|---:|---:|---:|
| pixel window | 3 x 640 | 8 bits | 1,920 | 3 x `srambank_256x4x16_6t122` = 6 KiB |
| tensor products | 3 x 638 | packed 61 in 64 bits | 15,312 | 3 x `srambank_256x4x64_6t122` = 24 KiB |
| NMS responses | 5 x 636 | sign-extended 52 in 64 bits | 25,440 | 5 x `srambank_256x4x64_6t122` = 40 KiB |

The row banks therefore allocate 70 KiB of the supplied SRAM macros and use
42,672 bytes logically.  Behavioral arrays are suitable for simulation only;
synthesis must instantiate wrappers whose black-box names, Liberty, LEF, and
read latency match these macros.

A 256-entry candidate FIFO stores 10-bit x, 9-bit y, four unsigned 54-bit
numerator/denominator fields, two signs, and a 16-bit command ID (253
meaningful bits/entry, with bits 255:253 required zero). The generated
simulation RTL uses a behavioral 256-bit array with an asynchronous head and
does not accept a push from a pre-edge-full state even when that edge pops.
The SystemC model uses that same non-fall-through rule. A physical replacement
can use four parallel 256x64 single-port macros plus a head prefetch register,
but it must preserve this observable ready/valid behavior and the seven-cycle
divider acceptance interval. That mapping would raise estimated allocated
SRAM from 70 KiB to 78 KiB; it is not part of the routed subpixel-only result.

## Common scheduled pipeline

The common scheduled IR encodes the following registered stages. SystemVerilog
implements the arithmetic cuts directly. The clocked SystemC model preserves
the same 20 accepted-edge actor latency, global-stall behavior, spatial state,
and ready/valid observations while collapsing some internal arithmetic into
equivalent host expressions.

| Stage | Operation |
|---:|---|
| 0 | accept pixel; issue two prior-row reads and current-row write |
| 1 | capture/reorder row data and update the three horizontal tap rows |
| 2 | register six signed Sobel pixel differences |
| 3 | add weighted differences and register signed-11 Gx/Gy |
| 4 | register Gx squared, Gy squared, and Gx*Gy |
| 5 | issue two product-row reads and current product-row write |
| 6 | capture/reorder product rows; update taps; register three row sums per tensor component |
| 7 | add row sums and register Sxx/Syy/Sxy |
| 8 | register trace, absolute Sxy, and widened multiplier operands |
| 9 | register 13x13 partial products for all three 25x25 products |
| 10 | register the two aligned partial-product sums per product |
| 11 | register final Sxx*Syy, Sxy squared, and trace squared products |
| 12 | register det and `trace_sq + (trace_sq << 3)` |
| 13 | register `(trace_sq << 5) + previous`, while delaying det |
| 14 | round/shift the k term, subtract it from det, and register R |
| 15 | issue four prior-response-row reads and current-response-row write |
| 16 | capture/reorder response rows and update five horizontal tap rows |
| 17 | register the 24 signed center-versus-neighbor comparison results |
| 18 | reduce comparisons with threshold and register x/y subpixel a/b terms |
| 19 | form divider operands and enqueue a candidate |

This is II=1 for accepted image tokens and has a 20-cycle arithmetic/control
latency from acceptance of the final spatially required pixel to candidate
FIFO insertion.  The four-row/four-column spatial lookahead is separate from
that latency.  A 1.0 ns target at ASAP7 TT/0.70 V/25 C is an initial
mapped-screen target, not a closure claim.

Each 25x25 unsigned multiply is explicitly decomposed into four registered
13x13-or-smaller partial products.  Stage 10 performs two aligned additions
and stage 11 the final addition.  Do not infer a monolithic combinational `*`
and merely register its output.  If characterized stage 9 or the wide stage
10/11 adders miss 1 ns, add a partial-product/CSA stage and regenerate both
models from the revised schedule.

At II=1 the datapath therefore owns three 11x11 gradient-product multipliers,
twelve 13x13-or-smaller response partial multipliers, eighteen tensor row-sum
adders plus six tensor final-sum adders, 24 parallel signed-52 NMS comparators, and two
iterative 54/55-bit compare-subtract datapaths for interpolation.  These are
not shareable across adjacent pixels without increasing the scan II; resource
sharing should be explored only as a separate Pareto point.

## Elastic behavior and divider

The raster pipeline uses one global advance enable.  A bubble may advance to
drain the pipe, but a held output candidate freezes every valid/data/tag
register, row counter, horizontal tap, and SRAM command.  SRAM data from a
previously issued read is allowed to arrive and remains held until its tag can
advance.  Input `ready` is low during a global hold.

The image pipeline holds only when its current NMS output is a corner that the
candidate FIFO cannot accept.  The final NMS token carries end-of-scan even if
it is not a corner; stage 19 publishes a sticky, command-tagged scan-complete
event only after that token advances.  The candidate FIFO, interpolator, point
FIFO, and DMA writer otherwise run independently.  All ready/valid payloads
remain stable while `valid && !ready`.

Use two parallel radix-2 fractional dividers, one for x and one for y; they
process the same candidate and therefore cannot reorder points. The candidate
stores `N=abs(a-b)` and `D=a+b`, with `N<=D`. Six compare/subtract iterations
compute the magnitude in internal Q7 for the mathematical offset
`N/(2*D)`. A seventh edge rounds once into external UQ10.6 and may accept the
next candidate. Measured no-stall latency and initiation interval are both
seven accepted clock edges.

The 5x5 NMS spacing limits a 632-pixel decision row to 211 candidates and the
whole valid rectangle to at most
`ceil(632/3)*ceil(472/3) = 33,338`, which fits a 16-bit count.  Even at the
7-cycle divider setting, a maximally dense row builds about 120 entries of
backlog; depth 256 covers that burst.  This is a performance argument, not a
correctness dependency: FIFO full always backpressures the image pipeline, so
arbitrary memory stalls cannot lose a candidate.

## DMA shell and output commit

Keep the compute core bus-neutral. The shell has versioned MMIO plus independent
ready/valid, 64-bit, single-beat DMA read-request/read-response and combined
write-request/write-response channels. A platform adapter can map these to an
AXI4, TileLink, or other SoC master. Required command state includes input
IOVA/physical address, output IOVA/physical address, output capacity, signed
64-bit threshold, 16-bit command ID, IRQ enable, and diagnostic counters.
Width/height are fixed capabilities (640/480); the input is exactly 307,200
contiguous bytes.  This implementation requires 8-byte-aligned input and
output DMA addresses; a software backend may use aligned bounce buffers when
the application pointers do not meet that contract.

Use this 32-bit little-endian MMIO map:

| Offset | Register | Contract |
|---:|---|---|
| 0x00 | ID | read-only `0x48415252` (`HARR`) |
| 0x04 | VERSION | read-only ABI major/minor |
| 0x08 | CAPABILITIES | UQ10.6, 64-bit DMA, count-last, IRQ, fixed VGA, abort/drain, little-endian |
| 0x0c | CONTROL | W1 `start`, `abort`, `clear_flags` |
| 0x10 | STATUS | busy, done, error, aborted, irq_pending, dma_quiesced, scan_finished |
| 0x14 | IRQ_ENABLE | level interrupt enable |
| 0x18 | IRQ_STATUS | pending; write-one-to-clear after observing terminal state |
| 0x1c | COMMAND_ID | unsigned 16-bit ID; nonzero write bits 31:16 are rejected |
| 0x20/24 | INPUT_ADDR_LO/HI | 64-bit IOVA/physical address |
| 0x28/2c | OUTPUT_ADDR_LO/HI | 64-bit IOVA/physical address |
| 0x30 | OUTPUT_CAPACITY | number of point records, at most 33,338 |
| 0x34/38 | THRESHOLD_LO/HI | signed 64-bit raw Harris response |
| 0x3c | IMAGE_GEOMETRY | writable configuration; must equal `{height=480,width=640}` |
| 0x40 | LAST_ERROR | first command error code |
| 0x44 | POINTS_WRITTEN | acknowledged point records |
| 0x48 | BYTES_READ | pixels accepted by the core |
| 0x4c | BYTES_WRITTEN | acknowledged output bytes, including final count on success |
| 0x50 | COMPLETED_COMMAND | zero-extended 16-bit completed command ID |
| 0x54 | SCRATCH | live read/write integration probe |
| 0x58 | BLOCK_BYTES | read-only MMIO block size, 92 bytes |

`start` is accepted only when idle and DMA-quiesced. It snapshots the current
configuration after validating alignment, overflow-safe ranges, disjointness,
capacity, and fixed geometry. Argument writes while busy are rejected without
changing the live context. `done`, `error`, `aborted`, and IRQ pending are
sticky until `clear_flags` or the next accepted command. IRQ is level-sensitive.

The implemented transport-neutral boundary permits at most one read and one
write to be outstanding. A read request carries an aligned 64-bit address and
returns one 64-bit word plus a two-bit response. A write request carries an
aligned address, one 64-bit word, eight byte strobes, and receives a two-bit
response. Every request remains stable until accepted, every accepted request
gets exactly one response, and no response may reorder. Burst coalescing,
multiple IDs, and fabric-specific protocol signals belong in a separately
verified platform adapter.

The software-visible layout is little-endian:

```cpp
struct alignas(8) HarrisOutput {
    uint16_t count;                  // byte offset 0; written last
    uint16_t xy[2 * 33338];          // x0,y0,x1,y1,... from byte offset 2
};
static_assert(offsetof(HarrisOutput, xy) == 2);
```

For a configurable smaller buffer, require an 8-byte-aligned output base,
program `capacity <= 33338`, and prove the
end-exclusive range `output + 2 + 4*capacity` without overflow.  Input and
output ranges must be disjoint.

The point packer forms aligned 64-bit stores with byte strobes.  Its first
point-data beat is based at `output+0` with strobes for bytes 2..7 only;
subsequent beats continue the byte stream, including records that cross a
beat.  It never asserts strobes for count bytes 0..1.  After the final point,
flush the partial beat and wait for every point-data write response.  Only then
issue a final aligned beat at `output+0` with strobes 0x03 and the 16-bit count.
Set success/done and IRQ only after that final write response and after every
read/write transaction is quiescent.  Thus count is both first in memory and
the last architectural store.

On a DMA error or abort, do not publish a successful count. Errors detected
before commit suppress the count request. A fabric error response to the final
count request does not prove that memory saw no side effect, so count is
unspecified on that path and software must ignore it. Drain or
isolate all accepted requests before setting `dma_quiesced`; software retains
the DMA mappings and ignores partial output until then. If a configured
capacity smaller than the detected point count is exhausted, this version
raises `OUTPUT_OVERFLOW`, aborts/drains, and leaves count zero; it does not
publish a truncated list. The fixed-size `HarrisOutput` capacity of 33,338
cannot overflow because of the NMS separation proof.

The asynchronous block reset is only legal after the platform reset controller
has cancelled or isolated the DMA master and guaranteed that no accepted
transaction can later touch the command buffers. Local reset clears transaction
bookkeeping and cannot itself prove that property. For software-visible
recovery, use ABORT and wait for MMIO quiescence; a host timeout never releases
buffer ownership.

The implemented input reader issues aligned single 64-bit beats and must not
read before or beyond the 307,200-byte range. A future burst adapter may
coalesce these beats without crossing the mapped range or a 4 KiB boundary. CPU
pointers are mapped/pinned to an IOVA or physical DMA address; a raw RISC-V
process virtual pointer is never written directly to MMIO.  The noncoherent
wrapper cleans the input, invalidates the output as required, uses release
ordering before start, and acquire ordering after completion.

## Required assertions and tests

Arithmetic and geometry:

- all stage values stay within the proved semantic bounds;
- Sobel/tensor/NMS coordinates are respectively in their exact valid ranges;
- every NMS winner satisfies threshold plus all 24 asymmetric tie comparisons;
- interpolation has `a>0`, `b>=0`, `D=a+b>0`, `N=abs(a-b)<=D`, and the
  mathematical offset `N/(2*D)` is at most one-half;
- every packed coordinate is in range and the UQ10.6 value is within half a
  pixel of its integer center;
- output count never exceeds capacity or 33,338, and point order is raster
  order.

State/protocol:

- stream payload and sideband are stable under valid without ready;
- no coordinate, bank-role, tap, or valid state advances under global hold;
- no row-bank access is out of range and no single-port bank reads and writes
  in one cycle;
- FIFO counts never underflow/overflow and a same-cycle SRAM FIFO conflict
  cannot drop the held candidate;
- no point-data write strobes touch bytes 0..1;
- final-count issue implies scan drained, all FIFOs/dividers empty, final point
  beat flushed, and zero outstanding point writes;
- done/IRQ imply a successful final-count response and output visibility;
- terminal events take priority over same-edge point acceptance and split-write
  continuation, so only requests already presented or accepted may drain;
- every terminal error/reset path eventually reaches quiescence under a fair
  bus, and no DMA request occurs after quiescence.

Verification should compare the C++ golden, SystemC model, and Verilated RTL
bit-for-bit on uniform images, impulses, checkerboards, corners near every
valid border, tied plateaus, randomized VGA frames, thresholds at response
boundaries, maximum-output patterns, output capacities 0/1/full, and injected
read/write errors.  Randomize input response gaps, all ready signals, response
latency, and reset/cancel timing.  Compare not only final points but also the
cycle-indexed accepted token trace and embedded schedule hash.

## Timing feedback priorities

Characterize the registered 11x11 product, 13x13 partial product, 50-bit
partial-product additions, 52-bit signed comparator, 54/55-bit divider
compare/subtract, SRAM-output role permutation, and NMS comparison reduction.
Record source/netlist/Liberty/constraint hashes and all unconstrained/electrical
violations.

Likely fixes, in order, are an extra multiplier reduction stage, splitting a
wide carry-propagate add, pipelining the bank-role permutation, or adding a
second reduction stage after the 24 NMS comparisons.  Any such change updates
the common schedule, schedule hash, latency metadata, SystemC, and RTL
together.  Mapped TT timing is screening evidence; a closure claim requires
routed parasitics, required process/voltage/temperature corners, setup and
hold, electrical checks, and macro timing coverage.

## Pitfalls that should become skill guidance

- Validate fixed-point range against the entire domain before generating an
  ABI; this design records UQ10.6 as a cross-artifact invariant.
- Freeze the exact Harris coefficient, rounding, border, tie, and interpolation
  policy before partition/codegen; the algorithm name alone is insufficient.
- Include spatial lookahead separately from arithmetic pipeline latency.
- A line-buffer count based on ideal dual-port RAM is invalid when the chosen
  SRAM macro is single-port; rotate N banks for an N-row window.
- A count-at-start output layout creates unaligned point data.  Byte strobes
  and final-store ordering must be part of the DMA contract and assertions.
- Divider throughput must be compared with the worst legal NMS burst, not just
  average image statistics; retain lossless backpressure anyway.
- Behavioral memories and a registered monolithic multiply can yield grossly
  misleading ASAP7 synthesis results.  Bind real macro views and expose the
  intended multiplier stage cuts.
