#ifndef HARRIS_TYPES_H_
#define HARRIS_TYPES_H_

#include <cstddef>
#include <cstdint>
#include <limits>
#include <type_traits>

namespace harris {

inline constexpr std::uint16_t kImageWidth = 640;
inline constexpr std::uint16_t kImageHeight = 480;
inline constexpr std::size_t kImagePixels =
    static_cast<std::size_t>(kImageWidth) * kImageHeight;

// Sobel (radius 1), 3x3 tensor window (radius 1), and 5x5 NMS
// (radius 2) leave centers x=[4,635], y=[4,475]. Two selected points
// cannot be within Chebyshev distance two, so this packing bound is exact
// enough for a fixed, allocation-free ABI and fits a uint16_t count.
inline constexpr std::uint16_t kValidXBegin = 4;
inline constexpr std::uint16_t kValidXEnd = 635;
inline constexpr std::uint16_t kValidYBegin = 4;
inline constexpr std::uint16_t kValidYEnd = 475;
inline constexpr std::size_t kValidWidth = kValidXEnd - kValidXBegin + 1U;
inline constexpr std::size_t kValidHeight = kValidYEnd - kValidYBegin + 1U;
inline constexpr std::size_t kMaximumCorners =
    ((kValidWidth + 2U) / 3U) * ((kValidHeight + 2U) / 3U);

// Every external coordinate uses unsigned Q10.6. The detector retains one
// guard fractional bit internally and rounds once when serializing.
inline constexpr unsigned kCoordinateFractionBits = 6;
inline constexpr std::uint16_t kCoordinateOne =
    static_cast<std::uint16_t>(1U << kCoordinateFractionBits);

struct alignas(8) HarrisOutput {
  std::uint16_t count;
  std::uint16_t xy[2U * kMaximumCorners];
};

static_assert(kMaximumCorners == 33338U);
static_assert(kMaximumCorners <= std::numeric_limits<std::uint16_t>::max());
static_assert(offsetof(HarrisOutput, count) == 0U);
static_assert(offsetof(HarrisOutput, xy) == sizeof(std::uint16_t));
static_assert(sizeof(HarrisOutput) >= sizeof(std::uint16_t) *
                                         (1U + 2U * kMaximumCorners));
static_assert(std::is_standard_layout_v<HarrisOutput>);
static_assert((static_cast<unsigned>(kImageWidth - 1U)
               << kCoordinateFractionBits) <=
              std::numeric_limits<std::uint16_t>::max());

enum class HarrisStatus : std::uint8_t {
  kOk = 0,
  kNullInput = 1,
  kNullOutput = 2,
  kAliasedBuffers = 3,
};

struct HarrisConfig {
  // Exact response is det(M) - (41/1024)*trace(M)^2. Threshold is strict.
  std::int64_t response_threshold = 8'000'000'000LL;
};

}  // namespace harris

#endif  // HARRIS_TYPES_H_
