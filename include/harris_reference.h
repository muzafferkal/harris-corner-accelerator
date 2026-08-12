#ifndef HARRIS_REFERENCE_H_
#define HARRIS_REFERENCE_H_

#include <cstdint>

#include "harris_types.h"

namespace harris {

// Detect corners in one tightly packed 640x480 8-bit monochrome image.
// Point words are written in scan order as x,y pairs. output->count is the
// final store on success, so a DMA implementation can use the same commit ABI.
HarrisStatus harris_corner_detect_vga(const std::uint8_t* input,
                                      HarrisOutput* output,
                                      HarrisConfig config = {});

// Convenience by-value form. Copy elision is expected; the pointer form is the
// stable accelerator/runtime ABI.
HarrisOutput harris_corner_detect_vga(const std::uint8_t* input,
                                      HarrisConfig config = {});

}  // namespace harris

#endif  // HARRIS_REFERENCE_H_

