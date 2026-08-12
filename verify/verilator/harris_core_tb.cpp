#include "Vharris_core.h"
#include "harris_reference.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <random>
#include <string>
#include <utility>
#include <vector>

#include "verilated.h"

namespace {

constexpr std::uint64_t kDefaultThreshold = 8'000'000'000ULL;
constexpr std::uint16_t kCommandId = 0x48a7;

[[noreturn]] void fail(const std::string& message) {
  std::cerr << "harris_core_tb: FAIL: " << message << '\n';
  std::exit(1);
}

void eval_low(Vharris_core& dut) {
  dut.clk = 0;
  dut.eval();
}

void rising_edge(Vharris_core& dut) {
  dut.clk = 1;
  dut.eval();
  dut.clk = 0;
  dut.eval();
}

void reset(Vharris_core& dut) {
  dut.rst_n = 0;
  dut.start_valid = 0;
  dut.pixel_valid = 0;
  dut.pixel_data = 0;
  dut.point_ready = 0;
  for (int cycle = 0; cycle < 5; ++cycle) {
    rising_edge(dut);
  }
  dut.rst_n = 1;
  rising_edge(dut);
  if (!dut.start_ready) {
    fail("core not start-ready after reset");
  }
}

std::size_t at(std::uint16_t x, std::uint16_t y) {
  return static_cast<std::size_t>(y) * harris::kImageWidth + x;
}

std::vector<std::uint8_t> constant_frame(std::uint8_t value) {
  return std::vector<std::uint8_t>(harris::kImagePixels, value);
}

std::vector<std::uint8_t> square_frame(std::uint16_t x0,
                                       std::uint16_t y0,
                                       std::uint16_t x1,
                                       std::uint16_t y1) {
  auto frame = constant_frame(0);
  for (std::uint16_t y = y0; y < y1; ++y) {
    for (std::uint16_t x = x0; x < x1; ++x) {
      frame[at(x, y)] = 255;
    }
  }
  return frame;
}

std::vector<std::uint8_t> random_frame(std::uint32_t seed) {
  std::mt19937 generator(seed);
  auto frame = constant_frame(0);
  for (auto& pixel : frame) {
    pixel = static_cast<std::uint8_t>(generator() & 0xffU);
  }
  return frame;
}

std::vector<std::pair<std::uint16_t, std::uint16_t>> golden(
    const std::vector<std::uint8_t>& frame) {
  auto output = std::make_unique<harris::HarrisOutput>();
  const auto status = harris::harris_corner_detect_vga(frame.data(), output.get());
  if (status != harris::HarrisStatus::kOk) {
    fail("golden model rejected test input");
  }
  std::vector<std::pair<std::uint16_t, std::uint16_t>> points;
  points.reserve(output->count);
  for (std::uint16_t i = 0; i < output->count; ++i) {
    points.emplace_back(output->xy[2U * i], output->xy[2U * i + 1U]);
  }
  return points;
}

void run_frame(Vharris_core& dut,
               const std::string& name,
               const std::vector<std::uint8_t>& frame,
               std::uint32_t stall_seed) {
  reset(dut);
  const auto expected = golden(frame);

  dut.start_threshold = kDefaultThreshold;
  dut.start_command_id = kCommandId;
  dut.start_valid = 1;
  eval_low(dut);
  if (!dut.start_ready) {
    fail(name + ": start was not accepted");
  }
  rising_edge(dut);
  dut.start_valid = 0;

  std::mt19937 stalls(stall_seed);
  std::size_t input_index = 0;
  std::vector<std::pair<std::uint16_t, std::uint16_t>> actual;
  constexpr std::uint64_t kCycleLimit = 5'000'000;
  std::uint64_t cycles = 0;

  while (!dut.done) {
    if (++cycles > kCycleLimit) {
      fail(name + ": timeout; pixels=" + std::to_string(input_index) +
           " points=" + std::to_string(actual.size()));
    }

    const bool offer_pixel = input_index < frame.size() &&
                             ((stalls() & 7U) != 0U);
    dut.pixel_valid = offer_pixel;
    dut.pixel_data = offer_pixel ? frame[input_index] : 0;
    dut.point_ready = ((stalls() & 3U) != 0U);
    eval_low(dut);

    const bool pixel_transfer = dut.pixel_valid && dut.pixel_ready;
    const bool point_transfer = dut.point_valid && dut.point_ready;
    const auto point_x = static_cast<std::uint16_t>(dut.point_x_uq10p6);
    const auto point_y = static_cast<std::uint16_t>(dut.point_y_uq10p6);
    const auto point_command = static_cast<std::uint16_t>(dut.point_command_id);
    rising_edge(dut);

    if (pixel_transfer) {
      ++input_index;
    }
    if (point_transfer) {
      if (point_command != kCommandId) {
        fail(name + ": command ID was not carried with a point");
      }
      actual.emplace_back(point_x, point_y);
    }
  }

  // Capture a transfer on the same edge that established done, if any.
  if (dut.point_valid) {
    fail(name + ": done asserted with a valid point still pending");
  }
  if (input_index != frame.size()) {
    fail(name + ": done before all input pixels were accepted");
  }
  if (actual.size() != expected.size()) {
    fail(name + ": point count mismatch, RTL=" + std::to_string(actual.size()) +
         " golden=" + std::to_string(expected.size()));
  }
  for (std::size_t i = 0; i < expected.size(); ++i) {
    if (actual[i] != expected[i]) {
      fail(name + ": point " + std::to_string(i) + " mismatch, RTL=(" +
           std::to_string(actual[i].first) + "," +
           std::to_string(actual[i].second) + ") golden=(" +
           std::to_string(expected[i].first) + "," +
           std::to_string(expected[i].second) + ")");
    }
  }

  std::cout << name << ": PASS; points=" << actual.size()
            << " cycles=" << cycles
            << " scan_stalls=" << dut.scan_stall_cycles << '\n';
}

}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vharris_core dut;
  run_frame(dut, "constant-127", constant_frame(127), 0x1001U);
  run_frame(dut, "center-square", square_frame(140, 100, 300, 220), 0x2002U);
  run_frame(dut, "right-square", square_frame(560, 200, 620, 300), 0x3003U);
  run_frame(dut, "random", random_frame(0x48415252U), 0x4004U);
  dut.final();
  std::cout << "harris_core_tb: PASS\n";
  return 0;
}
