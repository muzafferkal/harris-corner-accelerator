#include "Vharris_accel_top.h"
#include "harris_reference.h"
#include "harris_verilated_backend.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <memory>
#include <string>
#include <vector>

#include "verilated.h"

namespace {

constexpr std::int64_t kThreshold = 8'000'000'000LL;
constexpr std::uint16_t kCommandId = 0x41a7U;

[[noreturn]] void fail(const std::string& message) {
  std::cerr << "harris_accel_e2e_tb: FAIL: " << message << '\n';
  std::exit(1);
}

void check(bool condition, const std::string& message) {
  if (!condition) {
    fail(message);
  }
}

std::size_t at(std::uint16_t x, std::uint16_t y) {
  return static_cast<std::size_t>(y) * HARRIS_VGA_WIDTH + x;
}

void fill_rectangle(std::uint8_t* image, std::uint16_t x0,
                    std::uint16_t y0, std::uint16_t x1,
                    std::uint16_t y1) {
  for (std::uint16_t y = y0; y < y1; ++y) {
    for (std::uint16_t x = x0; x < x1; ++x) {
      image[at(x, y)] = 255;
    }
  }
}

void compare_against_golden(const std::uint8_t* image,
                            const harris_output& actual) {
  auto expected = std::make_unique<harris::HarrisOutput>();
  const auto status = harris::harris_corner_detect_vga(
      image, expected.get(), harris::HarrisConfig{kThreshold});
  check(status == harris::HarrisStatus::kOk,
        "C++ golden rejected the directed VGA image");
  check(actual.count == expected->count,
        "corner count differs from C++ golden: RTL=" +
            std::to_string(actual.count) + " golden=" +
            std::to_string(expected->count));
  for (std::uint16_t point = 0; point < expected->count; ++point) {
    const std::uint16_t actual_x = actual.xy[2U * point];
    const std::uint16_t actual_y = actual.xy[2U * point + 1U];
    const std::uint16_t expected_x = expected->xy[2U * point];
    const std::uint16_t expected_y = expected->xy[2U * point + 1U];
    if (actual_x != expected_x || actual_y != expected_y) {
      fail("UQ10.6 point " + std::to_string(point) +
           " differs: RTL=(" + std::to_string(actual_x) + "," +
           std::to_string(actual_y) + ") golden=(" +
           std::to_string(expected_x) + "," +
           std::to_string(expected_y) + ")");
    }
  }

  const bool exercised_tenth_integer_bit = std::any_of(
      actual.xy, actual.xy + 2U * actual.count,
      [](std::uint16_t value) { return value > (512U << 6U); });
  check(exercised_tenth_integer_bit,
        "directed test did not exercise a UQ10.6 coordinate above 512");
}

}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vharris_accel_top dut;
  HarrisVerilatedBackend platform(dut);
  platform.reset();

  // uint64_t backing makes the DMA alignment contract explicit.
  std::vector<std::uint64_t> input_words(
      HARRIS_VGA_INPUT_BYTES / sizeof(std::uint64_t), 0U);
  auto* image = reinterpret_cast<std::uint8_t*>(input_words.data());
  fill_rectangle(image, 140, 100, 300, 220);
  fill_rectangle(image, 560, 200, 620, 300);

  auto output = std::make_unique<harris_output>();
  std::memset(output.get(), 0xa5, sizeof(*output));
  output->count = 0xbeefU;

  harris_accel_request request{};
  request.input = image;
  request.output = output.get();
  request.output_capacity = HARRIS_MAXIMUM_CORNERS;
  request.threshold = kThreshold;
  request.command_id = kCommandId;

  platform.irq_enable(HARRIS_IRQ_DONE);
  check(platform.submit(request) == HARRIS_DRIVER_OK,
        "CPU wrapper could not submit the command");
  check(output->count == 0U,
        "CPU wrapper did not clear stale count before START");

  harris_accel_result result{};
  check(platform.wait(2'000'000U, result) == 1,
        "accelerator did not complete successfully");
  check(platform.collect(request, result) == HARRIS_DRIVER_OK,
        "CPU wrapper could not collect the completed output");

  compare_against_golden(image, *output);
  check(result.command_id == kCommandId, "completed command ID mismatch");
  check(result.error_code == HARRIS_ERROR_NONE,
        "accelerator reported an error");
  check(result.points_written == output->count,
        "POINTS_WRITTEN differs from committed count");
  check(result.bytes_read == HARRIS_VGA_INPUT_BYTES,
        "DMA did not consume exactly one VGA frame");
  check(result.bytes_written == 2U + 4U * output->count,
        "DMA byte accounting differs from payload plus count");
  check((result.status & HARRIS_STATUS_QUIESCED) != 0U,
        "DONE was visible before quiescence");
  check((result.status & HARRIS_STATUS_SCAN_FINISHED) != 0U,
        "DONE was visible before the scan finished");
  check(platform.count_was_last(),
        "count was not the final acknowledged DMA transaction");
  check(platform.dma_quiescent(),
        "DMA traffic remained after successful completion");
  check(platform.irq_asserted(), "completion interrupt was not asserted");
  platform.irq_ack(HARRIS_IRQ_DONE);
  check(!platform.irq_asserted(), "completion interrupt did not clear");

  check(platform.statistics().read_requests == HARRIS_VGA_INPUT_BYTES / 8U,
        "unexpected number of 64-bit DMA reads");
  std::cout << "directed-full-vga: PASS; points=" << output->count
            << " cycles=" << platform.statistics().cycles
            << " dma_reads=" << platform.statistics().read_requests
            << " dma_writes=" << platform.statistics().write_requests
            << " count_request_cycle="
            << platform.statistics().count_request_cycle
            << " count_response_cycle="
            << platform.statistics().count_response_cycle
            << '\n';

  // Restart without resetting the device. Per-command protocol accounting
  // must be fresh, and a prior count commit must not poison the next payload.
  platform.irq_ack(HARRIS_IRQ_DONE);
  request.command_id = static_cast<std::uint16_t>(kCommandId + 1U);
  output->count = 0xbeefU;
  check(platform.submit(request) == HARRIS_DRIVER_OK,
        "sequential command submission without reset failed");
  harris_accel_result sequential_result{};
  check(platform.wait(2'000'000U, sequential_result) == 1,
        "sequential command did not complete");
  check(platform.collect(request, sequential_result) == HARRIS_DRIVER_OK,
        "sequential command could not be collected");
  compare_against_golden(image, *output);
  check(sequential_result.command_id == request.command_id,
        "sequential command ID mismatch");
  check(platform.count_was_last(),
        "sequential command did not reset count-last accounting");
  check(platform.statistics().read_requests == HARRIS_VGA_INPUT_BYTES / 8U,
        "sequential command inherited read accounting");

  // Reset and abort a second command while a delayed DMA read is in flight.
  // The count commit must be suppressed and the externally visible command
  // may complete only after both the DMA and reset core are quiescent.
  platform.reset();
  request.command_id = kCommandId;
  std::memset(output.get(), 0x5a, sizeof(*output));
  output->count = 0x1234U;
  platform.irq_enable(HARRIS_IRQ_ABORTED);
  check(platform.submit(request) == HARRIS_DRIVER_OK,
        "CPU wrapper could not submit the abort test command");
  constexpr std::uint64_t kDelayedReadSearchLimit = 10'000U;
  std::uint64_t delayed_read_search_cycles = 0;
  while ((!platform.read_response_in_flight() ||
          platform.read_response_delay_cycles() < 2U) &&
         delayed_read_search_cycles < kDelayedReadSearchLimit) {
    platform.step();
    ++delayed_read_search_cycles;
  }
  check(platform.read_response_in_flight() &&
            platform.read_response_delay_cycles() >= 2U,
        "abort test could not reach a delayed outstanding read response");
  harris_accel_result aborted_result{};
  platform.abort();
  check(platform.read_response_in_flight(),
        "the delayed read response did not remain outstanding across ABORT");
  check(platform.wait(10'000U, aborted_result) == HARRIS_DRIVER_ABORTED,
        "aborted command did not drain and retire");
  check(platform.collect(request, aborted_result) == HARRIS_DRIVER_ABORTED,
        "collect accepted an aborted command as valid output");
  check(output->count == 0U, "aborted command committed a nonzero count");
  check(platform.statistics().count_request_cycle == 0U,
        "aborted command issued a count DMA transaction");
  check((aborted_result.status & HARRIS_STATUS_QUIESCED) != 0U,
        "aborted command retired before DMA/core quiescence");
  check(platform.dma_quiescent(),
        "DMA traffic remained after aborted completion");
  check(platform.irq_asserted(), "abort interrupt was not asserted");
  std::cout << "abort-and-drain: PASS; cycles="
            << platform.statistics().cycles
            << " dma_reads=" << platform.statistics().read_requests << '\n';

  dut.final();
  std::cout << "harris_accel_e2e_tb: PASS\n";
  return 0;
}
