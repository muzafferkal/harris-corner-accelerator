# Harris candidate FIFO formal check

This collateral bounded-proves the generated candidate FIFO against an independent
four-entry reference queue. Inputs, payloads, output readiness, and synchronous
`clear` are unconstrained. The proof checks occupancy/full/empty consistency,
in-order payload delivery through pointer wraparound and simultaneous push/pop,
and ready/valid payload stability while stalled.

The bounded covers demonstrate that the environment can fill the FIFO, perform
a simultaneous push/pop, and reach a wrapped-pointer state. The four-entry
instance is intentionally small enough for fast exhaustive state exploration;
the same parameterized RTL is used at depth 256 in the accelerator.

Run with the project EDA image:

```sh
docker run --rm -v "$PWD:/work" -w /work \
  build-custom-accelerators-eda:2026.08 \
  bash -lc 'sby -f formal/fifo_prove.sby && sby -f formal/fifo_cover.sby'
```

The proof does not replace end-to-end numerical equivalence or a liveness proof
under a fair consumer. It establishes local FIFO safety/order properties for
all input and backpressure sequences for 16 clock steps. This horizon is long
enough to reset, fill, drain, wrap both pointers, and exercise concurrency.
