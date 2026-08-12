#include "harris_reference.h"
#include "harris_stream_model.h"

#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <random>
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

std::vector<std::uint8_t> blank() {
  return std::vector<std::uint8_t>(harris::kImagePixels, 0U);
}

std::vector<std::pair<std::uint16_t, std::uint16_t>> run_stream(
    const std::vector<std::uint8_t>& image, bool apply_backpressure) {
  harris::HarrisStreamModel model;
  model.reset();
  CHECK(!model.scan_finished());
  CHECK(model.drained());
  CHECK(model.idle());
  CHECK(model.start(harris::HarrisConfig{}.response_threshold, 0x1234U));

  std::mt19937 ready_generator(0x5354524dU);
  std::size_t pixel = 0;
  std::vector<std::pair<std::uint16_t, std::uint16_t>> points;
  constexpr std::uint64_t kCycleLimit = 8'000'000U;
  for (std::uint64_t cycle = 0; cycle < kCycleLimit && !model.idle(); ++cycle) {
    const bool ready = !apply_backpressure || (ready_generator() % 7U != 0U);
    if (model.point_valid() && ready) {
      CHECK(model.point_command_id() == 0x1234U);
      points.emplace_back(model.point_x(), model.point_y());
    }
    const bool valid = pixel < image.size();
    const bool transfer = valid && model.input_ready();
    model.clock(valid, valid ? image[pixel] : 0U, ready);
    if (transfer) {
      ++pixel;
    }
  }
  CHECK(model.idle());
  CHECK(model.scan_finished());
  CHECK(model.drained());
  CHECK(pixel == image.size());
  return points;
}

void compare(const std::vector<std::uint8_t>& image,
             bool apply_backpressure = false) {
  const auto golden = harris::harris_corner_detect_vga(image.data());
  const auto points = run_stream(image, apply_backpressure);
  CHECK(points.size() == golden.count);
  for (std::size_t i = 0; i < points.size(); ++i) {
    if (points[i].first != golden.xy[2U * i] ||
        points[i].second != golden.xy[2U * i + 1U]) {
      std::cerr << "mismatch at point " << i << ": stream=("
                << points[i].first << ',' << points[i].second << ") golden=("
                << golden.xy[2U * i] << ',' << golden.xy[2U * i + 1U]
                << ")\n";
      std::abort();
    }
  }
}

void test_constant() {
  compare(blank());
}

void test_squares() {
  auto image = blank();
  for (std::uint16_t y = 100; y < 220; ++y) {
    for (std::uint16_t x = 140; x < 300; ++x) {
      image[at(x, y)] = 255U;
    }
  }
  for (std::uint16_t y = 200; y < 300; ++y) {
    for (std::uint16_t x = 560; x < 620; ++x) {
      image[at(x, y)] = 192U;
    }
  }
  compare(image, true);
}

void test_deterministic_noise() {
  auto image = blank();
  std::mt19937 generator(0x48415252U);
  for (auto& value : image) {
    value = static_cast<std::uint8_t>(generator() & 0xffU);
  }
  compare(image, true);
}

void test_subpixel_timing_and_full_fifo_boundary() {
  auto image = blank();
  std::mt19937 generator(0x4649464fU);
  for (auto& value : image) {
    value = static_cast<std::uint8_t>(generator() & 0xffU);
  }

  constexpr std::uint16_t kCommandId = 0xa55aU;
  harris::HarrisStreamModel model;
  model.reset();
  CHECK(model.start(harris::HarrisConfig{}.response_threshold, kCommandId));

  std::size_t pixel = 0;
  std::uint64_t edge = 0;
  constexpr std::uint64_t kFillLimit = 1'000'000U;

  // Hold the first result so the subpixel actor stops consuming.  Continue
  // the scan until the FIFO is full with a corner token held at its input.
  for (; edge < kFillLimit; ++edge) {
    const bool valid = pixel < image.size();
    const bool transfer = valid && model.input_ready();
    model.clock(valid, valid ? image[pixel] : 0U, false);
    if (transfer) {
      ++pixel;
    }
    if (model.candidate_occupancy() ==
            harris::HarrisStreamModel::kCandidateFifoDepth &&
        model.point_valid() && !model.input_ready()) {
      break;
    }
  }
  CHECK(edge < kFillLimit);
  CHECK(model.point_command_id() == kCommandId);

  // At full, the RTL FIFO denies its input even when its output pops on this
  // edge.  The held scan token must remain upstream and occupancy must fall.
  ++edge;
  model.clock(pixel < image.size(),
              pixel < image.size() ? image[pixel] : 0U, true);
  CHECK(model.candidate_accepted());
  CHECK(!model.candidate_enqueued());
  CHECK(!model.input_accepted());
  CHECK(model.candidate_occupancy() + 1U ==
        harris::HarrisStreamModel::kCandidateFifoDepth);
  const std::uint64_t first_accept_edge = edge;

  // The held token enters only on the following edge; this explicitly rejects
  // a fall-through full+pop+push model.
  const bool transfer = pixel < image.size() && model.input_ready();
  ++edge;
  model.clock(pixel < image.size(),
              pixel < image.size() ? image[pixel] : 0U, true);
  CHECK(model.input_accepted() == transfer);
  if (transfer) {
    ++pixel;
  }
  CHECK(!model.candidate_accepted());
  CHECK(model.candidate_enqueued());
  CHECK(model.candidate_occupancy() ==
        harris::HarrisStreamModel::kCandidateFifoDepth);

  std::deque<std::uint64_t> accepted_edges{first_accept_edge};
  std::uint64_t previous_accept = first_accept_edge;
  std::size_t publications = 0;
  bool saw_publish_and_accept_same_edge = false;
  constexpr std::uint64_t kTimingLimit = 10'000U;
  for (std::uint64_t iteration = 0;
       iteration < kTimingLimit && publications < 32U; ++iteration) {
    const bool valid = pixel < image.size();
    const bool input_transfer = valid && model.input_ready();
    ++edge;
    model.clock(valid, valid ? image[pixel] : 0U, true);
    if (input_transfer) {
      ++pixel;
    }
    if (model.candidate_accepted()) {
      CHECK(edge - previous_accept == 7U);
      previous_accept = edge;
      accepted_edges.push_back(edge);
    }
    if (model.point_published()) {
      CHECK(!accepted_edges.empty());
      CHECK(edge - accepted_edges.front() == 7U);
      accepted_edges.pop_front();
      CHECK(model.point_valid());
      CHECK(model.point_command_id() == kCommandId);
      ++publications;
    }
    saw_publish_and_accept_same_edge |=
        model.point_published() && model.candidate_accepted();
  }
  CHECK(publications == 32U);
  CHECK(saw_publish_and_accept_same_edge);

  model.abort();
  CHECK(!model.scan_finished());
  CHECK(model.drained());
  CHECK(model.idle());
}

}  // namespace

int main() {
  test_constant();
  test_squares();
  test_deterministic_noise();
  test_subpixel_timing_and_full_fifo_boundary();
  std::cout << "harris_stream_model_test: PASS\n";
  return 0;
}
