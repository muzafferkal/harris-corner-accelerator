# End-to-end Verilator integration

This test drives the same MMIO programming sequence as the bare-metal CPU
wrapper, services the accelerator's 64-bit DMA interfaces against aligned host
memory, and compares a complete 640x480 directed frame with the C++ golden
model.  It checks exact UQ10.6 point words, count-last ordering, DMA byte
accounting, quiescence, and completion IRQ behavior.

Run with `make -C verify/e2e test`.  The synthesizable SoC integration boundary
is `generated/rtl/harris_accel_top.sv`; a platform still needs to adapt its
bus-neutral MMIO and DMA ports to the selected RISC-V interconnect and handle
cache coherency/IOMMU address translation as appropriate.
