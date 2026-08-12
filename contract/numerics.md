# Harris numerical contract

- Input is one tightly packed 640x480 monochrome image of unsigned 8-bit pixels.
- Sobel derivatives use the conventional `[-1 0 1; -2 0 2; -1 0 1]`
  and transpose kernels, with exact signed integer arithmetic.
- The structure tensor is an unweighted 3x3 box sum of `Ix^2`, `Iy^2`, and
  `Ix*Iy`.
- Response is exactly `det(M) - floor((41*trace(M)^2 + 512)/1024)`,
  an integer approximation to the conventional `k=0.04` with round-to-nearest.
- A response must be strictly greater than the signed 64-bit threshold.
- NMS uses a 5x5 response window. Equal plateaus choose the first point in
  row-major order, yielding deterministic output and a finite packing bound.
- Sub-pixel interpolation independently fits a 1-D parabola in x and y from
  the center and immediate response neighbors. Non-concave or zero curvature
  gives zero offset. Offsets are rounded to nearest and clamped to +/-0.5 pixel.
- Internal coordinates carry seven fractional bits.

## Coordinate representation

Every external x and y coordinate is an unsigned 16-bit UQ10.6 value. This
covers the complete VGA frame with 1/64-pixel resolution. The interpolator keeps
one guard fractional bit internally and rounds exactly once at serialization.
