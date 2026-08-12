# Harris accelerator DMA/MMIO contract

The shell has a 32-bit, little-endian MMIO target and independent 64-bit DMA
read and write initiators. `*_req_valid` requests and their payload remain
stable until `*_req_ready`; exactly one response is expected for each accepted
request. A nonzero two-bit response is an error. The implementation keeps only
one read and one write outstanding, so it can be adapted directly to AXI,
TileLink, or a simple SoC fabric without reordering state.

The input is exactly 640x480 packed 8-bit grayscale pixels in raster order.
Input and output bases must be 8-byte aligned, fit in the 64-bit address space,
and not overlap. The output ABI is:

```
byte 0: uint16_t count
byte 2: uint16_t x0_uq10_6
byte 4: uint16_t y0_uq10_6
byte 6: uint16_t x1_uq10_6
...
```

Every coordinate is unsigned Q10.6. Point writes use byte strobes that leave
bytes 0 and 1 untouched. The shell waits for the core to be drained and for
the response to every point write, then performs a separate `strb=0x03` count
write at the output base. DONE/IRQ becomes visible only after the response to
that count transaction. Thus a CPU which observes DONE, performs an acquire or
I/O fence, and handles non-coherent caches as documented can treat `count` as
the publication/commit record.

Abort and a DMA error before commit suppress the count write. The shell creates
no new traffic, asserts `core_abort`, and lets only requests already presented
or accepted at the terminal edge drain before reporting QUIESCED. Terminal
events take priority over same-edge point capture and multi-beat continuation;
an accepted split first beat may remain as partial output, but its second beat
is not created after termination. If the final count request itself
receives an error response, its memory side effect is fabric-dependent; count
and the point area are unspecified and must not be consumed unless STATUS
reports successful DONE without ERROR. Configuration registers reject writes while BUSY;
IRQ_ENABLE, IRQ_STATUS (W1C), CONTROL.ABORT, and SCRATCH remain accessible.
COMMAND_ID is logically unsigned 16-bit in the 32-bit MMIO aperture. Reads
zero-extend it, and a write with any strobed nonzero bit 31:16 is rejected
without changing the latched ID; the same 16-bit tag travels through the scan,
candidate, interpolation, and completion paths.

`rst_ni` belongs to the platform reset domain and is not a substitute for
`CONTROL.ABORT`. Before asserting it during a command, the reset controller
must cancel or isolate the master at the fabric boundary and ensure that no
late request can touch command memory. The host retains mappings until that
out-of-band isolation acknowledgement. Normal software recovery uses ABORT and
waits for the MMIO QUIESCED bit.

ABORT can cancel a final-count request while it is still presented but has not
handshaken. Once that request is accepted, it cannot be retracted: the shell
waits for its response and reports success or error from that response. A
software timeout during this short commit-response interval therefore retains
buffer ownership and continues polling rather than treating ABORT as a fabric
transaction cancel.

The C runtime programs raw pointer values as DMA addresses. That is suitable
only for a bare-metal or identity-mapped RISC-V system. Under an OS/IOMMU, a
platform driver must map/pin the buffers, use their device-visible IOVAs, and
provide real cache maintenance (or coherent mappings); passing process virtual
addresses directly is not safe.

The generic shell does not include address translation, cache coherence, burst
coalescing, or a fabric-specific protocol adapter. It deliberately uses one
outstanding single-beat transaction for clarity and verification, so a
production integration should add burst reads/writes without weakening the
count-last response ordering.
