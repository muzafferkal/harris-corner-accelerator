# DMA buffer and completion contract

The C wrapper accepts ordinary pointers for a bare-metal or identity-mapped
RISC-V platform only when their numeric values are DMA-visible physical
addresses. A protected operating system must pin/map each buffer and program
the resulting IOVA instead; passing an arbitrary process virtual pointer to
MMIO is invalid.

Both buffers remain owned by the device from accepted `START` until
`STATUS.dma_quiesced` is observed with acquire ordering. This remains true on
success, DMA error, abort, and software timeout. A terminal flag is not by
itself a buffer-release event. After a timeout, software must retain the
mappings, request abort, and wait for `dma_quiesced` before reuse.

If timeout occurs while a final count request is pending but not accepted,
ABORT cancels it. If the request was already accepted, the shell cannot retract
the fabric transaction and waits for its response; software keeps polling and
retains ownership through that response and subsequent quiescence.

The asynchronous `rst_ni` input is a platform reset, not a drain command. It
clears the shell's transaction bookkeeping, so the SoC reset controller must
first cancel or isolate the DMA master and guarantee that no accepted request
can reach command memory later. Software must retain mappings until that
platform isolation acknowledgement. Asserting `rst_ni` alone while a fabric
transaction is outstanding is outside this block's contract and must never be
interpreted as DMA quiescence. Use `CONTROL.ABORT` for in-band recovery.

The writer never enables bytes 0 and 1 while storing points. After the scan,
candidate FIFO, interpolator, and point writer have drained, it waits for all
point write responses. It then writes the 16-bit count at output byte zero with
strobe `0x03`, waits for that response, and only then publishes done/IRQ. Thus
software can treat a newly visible count as the commit record for all preceding
point words.

The runtime first prepares the output cache range, stores a zero count, and
cleans that count to the memory contract before `START`. Abort and errors
before the final-count request therefore leave the commit record zero even
though payload bytes are unspecified. If the fabric reports an error for the
final count write, memory may nevertheless have observed that write; count is
then unspecified and must not be consumed. Software accepts count only after a
successful DONE with no ERROR and after quiescence. The successful final count
is requested only after all point responses and is published only after its
own successful response.
