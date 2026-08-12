#include "harris_reference.h"

#include <algorithm>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <iostream>
#include <random>
#include <vector>

int main() {
  std::vector<std::uint8_t> image(harris::kImagePixels);
  std::mt19937 generator(0x42454e43U);
  for (auto& pixel : image) {
    pixel = static_cast<std::uint8_t>(generator() & 0xffU);
  }
  harris::HarrisOutput output{};
  constexpr unsigned kWarmup = 2;
  constexpr unsigned kIterations = 10;
  for (unsigned i = 0; i < kWarmup; ++i) {
    (void)harris::harris_corner_detect_vga(image.data(), &output);
  }
  std::vector<double> samples;
  samples.reserve(kIterations);
  std::uint64_t checksum = 0;
  for (unsigned i = 0; i < kIterations; ++i) {
    const auto begin = std::chrono::steady_clock::now();
    (void)harris::harris_corner_detect_vga(image.data(), &output);
    const auto end = std::chrono::steady_clock::now();
    samples.push_back(
        std::chrono::duration<double, std::micro>(end - begin).count());
    checksum += output.count;
    if (output.count != 0U) {
      checksum += output.xy[0];
    }
  }
  std::sort(samples.begin(), samples.end());
  const double median = (samples[4] + samples[5]) / 2.0;
  std::cout << "frames=" << kIterations << " median_us=" << median
            << " min_us=" << samples.front() << " max_us=" << samples.back()
            << " checksum=" << checksum << '\n';
  return 0;
}
