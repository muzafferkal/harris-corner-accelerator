#include "harris_reference.h"
#include "harris_systemc.h"

#include <systemc>

#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <utility>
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

std::size_t at(std::uint16_t x, std::uint16_t y) {
  return static_cast<std::size_t>(y) * harris::kImageWidth + x;
}

}  // namespace

int sc_main(int, char**) {
  sc_core::sc_clock clk("clk", sc_core::sc_time(10, sc_core::SC_NS), 0.5,
                        sc_core::sc_time(5, sc_core::SC_NS), true);
  sc_core::sc_signal<bool> reset_n;
  sc_core::sc_signal<bool> start;
  sc_core::sc_signal<bool> abort;
  sc_core::sc_signal<sc_dt::sc_int<64>> threshold;
  sc_core::sc_signal<sc_dt::sc_uint<16>> command_id;
  sc_core::sc_signal<bool> input_valid;
  sc_core::sc_signal<bool> input_ready;
  sc_core::sc_signal<sc_dt::sc_uint<8>> input_pixel;
  sc_core::sc_signal<bool> point_valid;
  sc_core::sc_signal<bool> point_ready;
  sc_core::sc_signal<sc_dt::sc_uint<16>> point_x;
  sc_core::sc_signal<sc_dt::sc_uint<16>> point_y;
  sc_core::sc_signal<sc_dt::sc_uint<16>> point_command_id;
  sc_core::sc_signal<bool> scan_finished;
  sc_core::sc_signal<bool> drained;
  sc_core::sc_signal<sc_dt::sc_uint<64>> cycle_count;
  sc_core::sc_signal<sc_dt::sc_uint<32>> stall_count;

  harris::HarrisSystemC dut("dut");
  dut.clk(clk);
  dut.reset_n(reset_n);
  dut.start(start);
  dut.abort(abort);
  dut.threshold(threshold);
  dut.command_id(command_id);
  dut.input_valid(input_valid);
  dut.input_ready(input_ready);
  dut.input_pixel(input_pixel);
  dut.point_valid(point_valid);
  dut.point_ready(point_ready);
  dut.point_x_uq10p6(point_x);
  dut.point_y_uq10p6(point_y);
  dut.point_command_id(point_command_id);
  dut.scan_finished(scan_finished);
  dut.drained(drained);
  dut.cycle_count(cycle_count);
  dut.stall_count(stall_count);

  std::vector<std::uint8_t> image(harris::kImagePixels, 0U);
  for (std::uint16_t y = 100; y < 220; ++y) {
    for (std::uint16_t x = 140; x < 300; ++x) {
      image[at(x, y)] = 255U;
    }
  }
  const auto golden = harris::harris_corner_detect_vga(image.data());

  reset_n.write(false);
  start.write(false);
  abort.write(false);
  input_valid.write(false);
  input_pixel.write(0U);
  point_ready.write(true);
  threshold.write(harris::HarrisConfig{}.response_threshold);
  command_id.write(7U);
  sc_core::sc_start(sc_core::sc_time(16, sc_core::SC_NS));
  CHECK(!scan_finished.read());
  CHECK(drained.read());
  reset_n.write(true);
  start.write(true);
  // START and a presented pixel share an edge deliberately. RTL dedicates
  // that edge to initialization, so the SystemC adapter must not consume it.
  input_valid.write(true);
  input_pixel.write(0xa5U);
  sc_core::sc_start(sc_core::sc_time(10, sc_core::SC_NS));
  CHECK(cycle_count.read().to_uint64() == 0U);
  start.write(false);
  input_valid.write(false);

  std::size_t pixel_index = 0;
  std::vector<std::pair<std::uint16_t, std::uint16_t>> points;
  constexpr std::uint64_t kLimit = 2'000'000U;
  for (std::uint64_t cycle = 0; cycle < kLimit; ++cycle) {
    if (point_valid.read()) {
      CHECK(point_command_id.read().to_uint() == 7U);
      points.emplace_back(static_cast<std::uint16_t>(point_x.read().to_uint()),
                          static_cast<std::uint16_t>(point_y.read().to_uint()));
    }
    if (pixel_index < image.size()) {
      input_valid.write(true);
      input_pixel.write(image[pixel_index]);
    } else {
      input_valid.write(false);
    }
    const bool transfer = pixel_index < image.size() && input_ready.read();
    sc_core::sc_start(sc_core::sc_time(10, sc_core::SC_NS));
    if (transfer) {
      ++pixel_index;
    }
    if (pixel_index == image.size() && scan_finished.read() && drained.read()) {
      break;
    }
  }

  CHECK(pixel_index == image.size());
  CHECK(scan_finished.read());
  CHECK(drained.read());
  CHECK(points.size() == golden.count);
  for (std::size_t i = 0; i < points.size(); ++i) {
    CHECK(points[i].first == golden.xy[2U * i]);
    CHECK(points[i].second == golden.xy[2U * i + 1U]);
  }
  CHECK(cycle_count.read().to_uint64() >= harris::kImagePixels);
  std::cout << "harris_systemc_test: PASS cycles="
            << cycle_count.read().to_uint64() << " stalls="
            << stall_count.read().to_uint() << '\n';
  return 0;
}
