#include "Vharris_subpixel_test_top.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <random>
#include <string>
#include <vector>

#include "verilated.h"

namespace {

[[noreturn]] void fail(const std::string& message) {
  std::cerr << "harris_subpixel_tb: FAIL: " << message << '\n';
  std::exit(1);
}

void tick(Vharris_subpixel_test_top& dut) {
  dut.clk = 1;
  dut.eval();
  dut.clk = 0;
  dut.eval();
}

std::uint16_t interpolate(std::uint16_t coordinate,
                          std::uint64_t numerator,
                          std::uint64_t denominator,
                          bool negative) {
  std::uint64_t magnitude_q7 = 0;
  if (denominator != 0) {
    magnitude_q7 = (numerator * 64U + denominator / 2U) / denominator;
  }
  magnitude_q7 = std::min<std::uint64_t>(magnitude_q7, 64U);
  const auto base_q7 = static_cast<std::int32_t>(coordinate) * 128;
  const auto adjusted = negative
      ? base_q7 - static_cast<std::int32_t>(magnitude_q7)
      : base_q7 + static_cast<std::int32_t>(magnitude_q7);
  return static_cast<std::uint16_t>((adjusted + 1) / 2);
}

void one(Vharris_subpixel_test_top& dut,
         std::uint16_t x,
         std::uint16_t y,
         std::uint64_t nx,
         std::uint64_t dx,
         bool negx,
         std::uint64_t ny,
         std::uint64_t dy,
         bool negy,
         std::uint16_t command,
         unsigned hold_cycles) {
  while (!dut.candidate_ready) {
    tick(dut);
  }
  dut.candidate_x = x;
  dut.candidate_y = y;
  dut.candidate_x_numerator = nx;
  dut.candidate_x_denominator = dx;
  dut.candidate_x_negative = negx;
  dut.candidate_y_numerator = ny;
  dut.candidate_y_denominator = dy;
  dut.candidate_y_negative = negy;
  dut.candidate_command_id = command;
  dut.candidate_valid = 1;
  tick(dut);
  dut.candidate_valid = 0;

  unsigned latency = 0;
  while (!dut.point_valid) {
    if (++latency > 12) {
      fail("divider timeout");
    }
    tick(dut);
  }
  if (latency != 7) {
    fail("expected seven-cycle accepted-candidate to visible-result latency, got " +
         std::to_string(latency));
  }

  const auto expected_x = interpolate(x, nx, dx, negx);
  const auto expected_y = interpolate(y, ny, dy, negy);
  if (dut.point_x_uq10p6 != expected_x || dut.point_y_uq10p6 != expected_y ||
      dut.point_command_id != command) {
    fail("numeric or command mismatch");
  }

  dut.point_ready = 0;
  for (unsigned i = 0; i < hold_cycles; ++i) {
    const auto held_x = dut.point_x_uq10p6;
    const auto held_y = dut.point_y_uq10p6;
    tick(dut);
    if (!dut.point_valid || dut.point_x_uq10p6 != held_x ||
        dut.point_y_uq10p6 != held_y) {
      fail("ready/valid payload changed while stalled");
    }
  }
  dut.point_ready = 1;
  tick(dut);
  dut.point_ready = 0;
  if (dut.point_valid) {
    fail("point did not retire");
  }
}

void set_candidate(Vharris_subpixel_test_top& dut, std::uint16_t index) {
  dut.candidate_x = static_cast<std::uint16_t>(100U + index);
  dut.candidate_y = static_cast<std::uint16_t>(200U + index);
  dut.candidate_x_numerator = 1;
  dut.candidate_x_denominator = 2;
  dut.candidate_x_negative = 0;
  dut.candidate_y_numerator = 1;
  dut.candidate_y_denominator = 2;
  dut.candidate_y_negative = 1;
  dut.candidate_command_id = static_cast<std::uint16_t>(0x7000U + index);
}

void check_initiation_interval(Vharris_subpixel_test_top& dut) {
  constexpr unsigned kTransactions = 4;
  std::vector<unsigned> accepted_edges;
  std::vector<std::uint16_t> output_commands;
  unsigned sent = 0;
  unsigned cycles = 0;
  dut.point_ready = 1;
  dut.candidate_valid = 1;
  set_candidate(dut, 0);

  while (output_commands.size() < kTransactions) {
    const bool accept = dut.candidate_valid && dut.candidate_ready;
    if (dut.point_valid && dut.point_ready) {
      output_commands.push_back(dut.point_command_id);
    }
    if (accept) {
      accepted_edges.push_back(cycles);
    }
    tick(dut);
    ++cycles;
    if (accept) {
      ++sent;
      if (sent < kTransactions) {
        set_candidate(dut, static_cast<std::uint16_t>(sent));
      } else {
        dut.candidate_valid = 0;
      }
    }
    if (cycles > 80) {
      fail("II measurement timed out");
    }
  }

  if (accepted_edges.size() != kTransactions) {
    fail("II measurement accepted the wrong transaction count");
  }
  for (std::size_t i = 1; i < accepted_edges.size(); ++i) {
    if (accepted_edges[i] - accepted_edges[i - 1] != 7U) {
      fail("declared II=7 but measured acceptance spacing " +
           std::to_string(accepted_edges[i] - accepted_edges[i - 1]));
    }
  }
  for (std::uint16_t i = 0; i < kTransactions; ++i) {
    if (output_commands[i] != static_cast<std::uint16_t>(0x7000U + i)) {
      fail("II stream reordered command IDs");
    }
  }
  dut.point_ready = 0;
}

}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vharris_subpixel_test_top dut;
  dut.rst_n = 0;
  dut.clear = 0;
  dut.candidate_valid = 0;
  dut.point_ready = 0;
  for (int i = 0; i < 4; ++i) tick(dut);
  dut.rst_n = 1;
  tick(dut);

  one(dut, 4, 4, 0, 1, false, 0, 1, false, 1, 2);
  one(dut, 635, 475, 1, 1, false, 1, 1, true, 2, 3);
  one(dut, 512, 300, 1, 2, false, 1, 2, true, 3, 0);
  one(dut, 200, 100, 0, 0, true, 0, 0, false, 4, 1);
  check_initiation_interval(dut);

  std::mt19937_64 random(0x535542504958454cULL);
  constexpr std::uint64_t kMask54 = (std::uint64_t{1} << 54U) - 1U;
  for (std::uint16_t i = 0; i < 500; ++i) {
    const auto dx = (random() & kMask54) | 1U;
    const auto dy = (random() & kMask54) | 1U;
    const auto nx = random() % (dx + 1U);
    const auto ny = random() % (dy + 1U);
    one(dut,
        static_cast<std::uint16_t>(4U + random() % 632U),
        static_cast<std::uint16_t>(4U + random() % 472U),
        nx, dx, (random() & 1U) != 0,
        ny, dy, (random() & 1U) != 0,
        static_cast<std::uint16_t>(0x1000U + i),
        static_cast<unsigned>(random() % 4U));
  }

  dut.final();
  std::cout << "harris_subpixel_tb: PASS; vectors=504\n";
  return 0;
}
