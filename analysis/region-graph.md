# Harris region graph and partition

The analyzed unit is `harris_corner_detect_vga`. Its dense internal dataflow is:

```text
307,200 input bytes
  -> 3x3 Sobel
  -> Ix2 / Iy2 / IxIy
  -> 3x3 tensor sums
  -> det - (41/1024) trace2
  -> deterministic 5x5 NMS
  -> two-axis subpixel interpolation
  -> ordered UQ10.6 point records
```

The full region is selected. Cutting after Sobel would expose about 1.2 MiB of
signed gradient traffic per frame; cutting after response generation would
expose about 2.4 MiB of response traffic. The selected boundary exposes one
307,200-byte image, a small command record, and four bytes per detected point.
Internally, all intermediate traffic remains in line stores and FIFOs.

CPU responsibilities are buffer allocation, cache maintenance where required,
MMIO command submission, interrupt or polling completion, status handling, and
buffer lifetime. The accelerator owns image DMA, the complete Harris pipeline,
ordered point DMA, and the final count commit.

The candidate is statically legal because frame dimensions and strides are
fixed, buffers must be aligned and non-overlapping, the threshold is latched at
start, output capacity is checked, and all arithmetic widths are explicit.
No speculative CPU fallback can race an accepted accelerator command.
