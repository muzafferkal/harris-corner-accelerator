# Operation and storage estimate

The steady scan accepts one pixel per cycle when downstream storage is
available. One VGA command therefore has a lower bound of 307,200 scan cycles,
plus pipeline drain, interpolation work, and DMA stalls.

The workload estimate used for candidate ranking counts about 30.0 million
integer arithmetic/comparison operations per frame. It intentionally treats
coefficient shifts as operations and treats each 24-way NMS comparison as one
operation. This is a ranking estimate, not a synthesis cell count.

Estimated physical local-memory allocation is 78 KiB. The listed logical
payloads occupy roughly 52 KiB before elasticity/register overhead:

- three 640x16-bit pixel-row banks: 3.75 KiB;
- three 638x64-bit tensor-product banks: 14.95 KiB;
- five 636x64-bit response banks: 24.84 KiB;
- 256x256-bit candidate FIFO: 8 KiB;
- input and point elasticity plus registers: under 4 KiB;
- physical macro rounding and guard allocation bring the budget to 78 KiB.

The exact response width is signed 52 bits. Sobel gradients are signed 11 bits,
tensor sums are at most 24/25 bits, and intermediate response products use up to
56 unsigned bits before the final signed subtraction.
