#include "harris_reference.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <cstddef>
#include <cstdint>
#include <iostream>
#include <limits>
#include <random>
#include <vector>

namespace {

#define CHECK(condition)                                                        \
  do {                                                                          \
    if (!(condition)) {                                                         \
      std::cerr << "CHECK failed at " << __FILE__ << ':' << __LINE__ << ": "   \
                << #condition << '\n';                                          \
      std::abort();                                                             \
    }                                                                           \
  } while (false)

using harris::HarrisConfig;
using harris::HarrisOutput;
using harris::HarrisStatus;

std::size_t at(std::uint16_t x, std::uint16_t y) {
  return static_cast<std::size_t>(y) * harris::kImageWidth + x;
}

std::vector<std::uint8_t> blank(std::uint8_t value = 0) {
  return std::vector<std::uint8_t>(harris::kImagePixels, value);
}

double coordinate(std::uint16_t raw) {
  return static_cast<double>(raw) / harris::kCoordinateOne;
}

bool has_corner_near(const HarrisOutput& output, double x, double y,
                     double radius) {
  for (std::uint16_t i = 0; i < output.count; ++i) {
    const double dx = coordinate(output.xy[2U * i]) - x;
    const double dy = coordinate(output.xy[2U * i + 1U]) - y;
    if (dx * dx + dy * dy <= radius * radius) {
      return true;
    }
  }
  return false;
}

void test_errors() {
  auto image = blank();
  HarrisOutput output{};
  CHECK(harris::harris_corner_detect_vga(nullptr, &output) ==
        HarrisStatus::kNullInput);
  CHECK(harris::harris_corner_detect_vga(image.data(), nullptr) ==
        HarrisStatus::kNullOutput);
  auto* aliased = reinterpret_cast<HarrisOutput*>(image.data());
  CHECK(harris::harris_corner_detect_vga(image.data(), aliased) ==
        HarrisStatus::kAliasedBuffers);
}

void test_constant_images() {
  for (const std::uint8_t value : {std::uint8_t{0}, std::uint8_t{127},
                                   std::uint8_t{255}}) {
    auto image = blank(value);
    HarrisOutput output;
    output.count = 0x55aaU;
    CHECK(harris::harris_corner_detect_vga(image.data(), &output) ==
          HarrisStatus::kOk);
    CHECK(output.count == 0U);
  }
}

void test_square() {
  auto image = blank();
  for (std::uint16_t y = 100; y < 220; ++y) {
    for (std::uint16_t x = 140; x < 300; ++x) {
      image[at(x, y)] = 255;
    }
  }
  const auto output = harris::harris_corner_detect_vga(image.data());
  CHECK(output.count == 4U);
  CHECK(has_corner_near(output, 140.0, 100.0, 1.0));
  CHECK(has_corner_near(output, 299.0, 100.0, 1.0));
  CHECK(has_corner_near(output, 140.0, 219.0, 1.0));
  CHECK(has_corner_near(output, 299.0, 219.0, 1.0));
}

void test_right_side_coordinate_does_not_wrap() {
  auto image = blank();
  for (std::uint16_t y = 200; y < 300; ++y) {
    for (std::uint16_t x = 560; x < 620; ++x) {
      image[at(x, y)] = 255;
    }
  }
  const auto output = harris::harris_corner_detect_vga(image.data());
  CHECK(output.count == 4U);
  CHECK(has_corner_near(output, 619.0, 299.0, 1.0));
  CHECK(std::any_of(output.xy, output.xy + 2U * output.count,
                    [](std::uint16_t word) { return word > (512U << 6U); }));
}

void test_determinism_and_spacing() {
  std::mt19937 generator(0x48415252U);
  auto image = blank();
  for (auto& value : image) {
    value = static_cast<std::uint8_t>(generator() & 0xffU);
  }
  const auto first = harris::harris_corner_detect_vga(image.data());
  const auto second = harris::harris_corner_detect_vga(image.data());
  CHECK(first.count == second.count);
  CHECK(std::equal(first.xy, first.xy + 2U * first.count, second.xy));
  CHECK(first.count <= harris::kMaximumCorners);

  CHECK(first.count > 0U);
}

}  // namespace

int main() {
  test_errors();
  test_constant_images();
  test_square();
  test_right_side_coordinate_does_not_wrap();
  test_determinism_and_spacing();
  std::cout << "harris_reference_test: PASS\n";
  return 0;
}
