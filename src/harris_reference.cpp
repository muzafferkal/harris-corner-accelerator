#include "harris_reference.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <vector>

namespace harris {
namespace {

constexpr std::size_t index(std::size_t x, std::size_t y) {
  return y * kImageWidth + x;
}

bool ranges_overlap(const void* a, std::size_t a_size, const void* b,
                    std::size_t b_size) {
  const auto a_begin = reinterpret_cast<std::uintptr_t>(a);
  const auto b_begin = reinterpret_cast<std::uintptr_t>(b);
  if (a_size > std::numeric_limits<std::uintptr_t>::max() - a_begin ||
      b_size > std::numeric_limits<std::uintptr_t>::max() - b_begin) {
    return true;
  }
  const auto a_end = a_begin + a_size;
  const auto b_end = b_begin + b_size;
  return a_begin < b_end && b_begin < a_end;
}

std::int64_t rounded_divide(std::int64_t numerator,
                            std::int64_t denominator) {
  if (denominator == 0) {
    return 0;
  }
  const bool negative = (numerator < 0) != (denominator < 0);
  const std::uint64_t magnitude_n = numerator < 0
      ? static_cast<std::uint64_t>(-(numerator + 1)) + 1U
      : static_cast<std::uint64_t>(numerator);
  const std::uint64_t magnitude_d = denominator < 0
      ? static_cast<std::uint64_t>(-(denominator + 1)) + 1U
      : static_cast<std::uint64_t>(denominator);
  const std::uint64_t rounded = (magnitude_n + magnitude_d / 2U) / magnitude_d;
  return negative ? -static_cast<std::int64_t>(rounded)
                  : static_cast<std::int64_t>(rounded);
}

std::int16_t subpixel_offset_q7(std::int64_t lower,
                                std::int64_t center,
                                std::int64_t upper) {
  const std::int64_t curvature = lower - 2 * center + upper;
  if (curvature >= 0) {
    return 0;
  }
  // peak = (lower-upper)/(2*curvature); Q7 multiplies this by 128.
  const std::int64_t numerator = (lower - upper) * 64;
  const std::int64_t offset = rounded_divide(numerator, curvature);
  return static_cast<std::int16_t>(std::clamp<std::int64_t>(offset, -64, 64));
}

std::uint16_t serialize_coordinate(std::uint16_t integer,
                                   std::int16_t offset_q7) {
  const std::int32_t coordinate_q7 =
      static_cast<std::int32_t>(integer) * 128 + offset_q7;
  // Full VGA uses UQ10.6, so round Q7 once to Q6. Coordinates are positive
  // in the valid ROI, making this unsigned rounding rule exact and simple.
  const std::int32_t coordinate_q6 = (coordinate_q7 + 1) / 2;
  return static_cast<std::uint16_t>(coordinate_q6);
}

}  // namespace

HarrisStatus harris_corner_detect_vga(const std::uint8_t* input,
                                      HarrisOutput* output,
                                      HarrisConfig config) {
  if (input == nullptr) {
    return HarrisStatus::kNullInput;
  }
  if (output == nullptr) {
    return HarrisStatus::kNullOutput;
  }
  if (ranges_overlap(input, kImagePixels, output, sizeof(*output))) {
    return HarrisStatus::kAliasedBuffers;
  }

  std::vector<std::int16_t> gx(kImagePixels, 0);
  std::vector<std::int16_t> gy(kImagePixels, 0);
  for (std::size_t y = 1; y + 1U < kImageHeight; ++y) {
    for (std::size_t x = 1; x + 1U < kImageWidth; ++x) {
      const auto p00 = static_cast<std::int16_t>(input[index(x - 1U, y - 1U)]);
      const auto p01 = static_cast<std::int16_t>(input[index(x, y - 1U)]);
      const auto p02 = static_cast<std::int16_t>(input[index(x + 1U, y - 1U)]);
      const auto p10 = static_cast<std::int16_t>(input[index(x - 1U, y)]);
      const auto p12 = static_cast<std::int16_t>(input[index(x + 1U, y)]);
      const auto p20 = static_cast<std::int16_t>(input[index(x - 1U, y + 1U)]);
      const auto p21 = static_cast<std::int16_t>(input[index(x, y + 1U)]);
      const auto p22 = static_cast<std::int16_t>(input[index(x + 1U, y + 1U)]);
      gx[index(x, y)] = static_cast<std::int16_t>(
          -p00 + p02 - 2 * p10 + 2 * p12 - p20 + p22);
      gy[index(x, y)] = static_cast<std::int16_t>(
          -p00 - 2 * p01 - p02 + p20 + 2 * p21 + p22);
    }
  }

  constexpr auto kInvalidResponse = std::numeric_limits<std::int64_t>::min();
  std::vector<std::int64_t> response(kImagePixels, kInvalidResponse);
  for (std::size_t y = 2; y + 2U < kImageHeight; ++y) {
    for (std::size_t x = 2; x + 2U < kImageWidth; ++x) {
      std::int64_t sxx = 0;
      std::int64_t syy = 0;
      std::int64_t sxy = 0;
      for (std::int16_t dy = -1; dy <= 1; ++dy) {
        for (std::int16_t dx = -1; dx <= 1; ++dx) {
          const auto xx = static_cast<std::size_t>(static_cast<std::int64_t>(x) + dx);
          const auto yy = static_cast<std::size_t>(static_cast<std::int64_t>(y) + dy);
          const auto grad_x = static_cast<std::int64_t>(gx[index(xx, yy)]);
          const auto grad_y = static_cast<std::int64_t>(gy[index(xx, yy)]);
          sxx += grad_x * grad_x;
          syy += grad_y * grad_y;
          sxy += grad_x * grad_y;
        }
      }
      const std::int64_t trace = sxx + syy;
      const std::int64_t trace_squared = trace * trace;
      response[index(x, y)] = sxx * syy - sxy * sxy -
                              (41 * trace_squared + 512) / 1024;
    }
  }

  std::uint16_t count = 0;
  for (std::uint16_t y = kValidYBegin; y <= kValidYEnd; ++y) {
    for (std::uint16_t x = kValidXBegin; x <= kValidXEnd; ++x) {
      const std::int64_t center = response[index(x, y)];
      if (center <= config.response_threshold) {
        continue;
      }
      bool maximum = true;
      for (std::int16_t dy = -2; dy <= 2 && maximum; ++dy) {
        for (std::int16_t dx = -2; dx <= 2; ++dx) {
          if (dx == 0 && dy == 0) {
            continue;
          }
          const auto nx = static_cast<std::uint16_t>(static_cast<std::int32_t>(x) + dx);
          const auto ny = static_cast<std::uint16_t>(static_cast<std::int32_t>(y) + dy);
          const std::int64_t neighbor = response[index(nx, ny)];
          const bool earlier = ny < y || (ny == y && nx < x);
          if (neighbor > center || (neighbor == center && earlier)) {
            maximum = false;
            break;
          }
        }
      }
      if (!maximum) {
        continue;
      }

      const std::int16_t dx_q7 = subpixel_offset_q7(
          response[index(x - 1U, y)], center, response[index(x + 1U, y)]);
      const std::int16_t dy_q7 = subpixel_offset_q7(
          response[index(x, y - 1U)], center, response[index(x, y + 1U)]);
      output->xy[2U * count] = serialize_coordinate(x, dx_q7);
      output->xy[2U * count + 1U] = serialize_coordinate(y, dy_q7);
      ++count;
    }
  }

  // This release fence is compiler-visible documentation of the hardware ABI:
  // every point payload is committed before count makes the result visible.
  std::atomic_signal_fence(std::memory_order_release);
  output->count = count;
  return HarrisStatus::kOk;
}

HarrisOutput harris_corner_detect_vga(const std::uint8_t* input,
                                      HarrisConfig config) {
  HarrisOutput output{};
  (void)harris_corner_detect_vga(input, &output, config);
  return output;
}

}  // namespace harris
