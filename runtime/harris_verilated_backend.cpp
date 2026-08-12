#include "harris_verilated_backend.h"

#include "Vharris_accel_top.h"

#include <atomic>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <string>

#include "verilated.h"

namespace {

bool ranges_overlap(std::uint64_t first, std::uint64_t first_size,
                    std::uint64_t second, std::uint64_t second_size) {
  const std::uint64_t first_end = first + first_size;
  const std::uint64_t second_end = second + second_size;
  if (first_end < first || second_end < second) {
    return true;
  }
  return first < second_end && second < first_end;
}

}  // namespace

HarrisVerilatedBackend::HarrisVerilatedBackend(Vharris_accel_top& dut)
    : dut_(dut) {}

void HarrisVerilatedBackend::drive_dma_inputs() {
  // Deterministic request backpressure and response latency ensure the
  // integration does not accidentally depend on a zero-wait-state fabric.
  dut_.dma_rd_req_ready_i = (statistics_.cycles % 13U) != 3U;
  dut_.dma_wr_req_ready_i = (statistics_.cycles % 11U) != 5U;

  dut_.dma_rd_rsp_valid_i =
      read_response_pending_ && read_response_delay_ == 0U;
  dut_.dma_rd_rsp_data_i = read_response_data_;
  dut_.dma_rd_rsp_resp_i = 0;

  dut_.dma_wr_rsp_valid_i =
      write_response_pending_ && write_response_delay_ == 0U;
  dut_.dma_wr_rsp_resp_i = 0;
}

bool HarrisVerilatedBackend::host_read_valid(std::uint64_t address) const {
  if ((address & 7U) != 0U || address < input_address_) {
    return false;
  }
  const std::uint64_t offset = address - input_address_;
  return offset <= static_cast<std::uint64_t>(HARRIS_VGA_INPUT_BYTES) - 8U;
}

bool HarrisVerilatedBackend::host_write_valid(std::uint64_t address,
                                               std::uint8_t strobe) const {
  if ((address & 7U) != 0U || address < output_address_) {
    return false;
  }
  const std::uint64_t offset = address - output_address_;
  for (unsigned lane = 0; lane < 8U; ++lane) {
    if ((strobe & (1U << lane)) != 0U && offset + lane >= output_bytes_) {
      return false;
    }
  }
  return strobe != 0U;
}

std::uint64_t HarrisVerilatedBackend::read_host_word(
    std::uint64_t address) const {
  if (!host_read_valid(address)) {
    throw std::runtime_error("DMA read escaped the submitted VGA input");
  }
  std::uint64_t word = 0;
  std::memcpy(&word,
              reinterpret_cast<const void*>(static_cast<std::uintptr_t>(address)),
              sizeof(word));
  return word;
}

void HarrisVerilatedBackend::write_host_word(std::uint64_t address,
                                              std::uint64_t data,
                                              std::uint8_t strobe) {
  if (!host_write_valid(address, strobe)) {
    throw std::runtime_error("DMA write escaped the submitted output buffer");
  }
  auto* destination = reinterpret_cast<std::uint8_t*>(
      static_cast<std::uintptr_t>(address));
  for (unsigned lane = 0; lane < 8U; ++lane) {
    if ((strobe & (1U << lane)) != 0U) {
      destination[lane] = static_cast<std::uint8_t>(data >> (8U * lane));
    }
  }
}

void HarrisVerilatedBackend::clock_cycle() {
  if (output_ != nullptr && !count_request_seen_ && output_->count != 0U) {
    throw std::runtime_error("output count changed before the final DMA commit");
  }

  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();

  const bool read_request_fire =
      dut_.dma_rd_req_valid_o && dut_.dma_rd_req_ready_i;
  const bool read_response_fire =
      dut_.dma_rd_rsp_valid_i && dut_.dma_rd_rsp_ready_o;
  const bool write_request_fire =
      dut_.dma_wr_req_valid_o && dut_.dma_wr_req_ready_i;
  const bool write_response_fire =
      dut_.dma_wr_rsp_valid_i && dut_.dma_wr_rsp_ready_o;

  const std::uint64_t read_address = dut_.dma_rd_req_addr_o;
  const std::uint64_t write_address = dut_.dma_wr_req_addr_o;
  const std::uint64_t write_data = dut_.dma_wr_req_data_o;
  const std::uint8_t write_strobe = dut_.dma_wr_req_strb_o;

  dut_.clk_i = 1;
  dut_.eval();
  ++statistics_.cycles;

  if (read_response_fire) {
    read_response_pending_ = false;
  } else if (read_response_pending_ && read_response_delay_ != 0U) {
    --read_response_delay_;
  }
  if (write_response_fire) {
    if (write_response_is_count_) {
      statistics_.count_response_cycle = statistics_.cycles;
    } else {
      ++statistics_.payload_write_responses;
    }
    write_response_pending_ = false;
    write_response_is_count_ = false;
  } else if (write_response_pending_ && write_response_delay_ != 0U) {
    --write_response_delay_;
  }

  if (read_request_fire) {
    if (read_response_pending_) {
      throw std::runtime_error("more than one DMA read became outstanding");
    }
    read_response_data_ = read_host_word(read_address);
    read_response_pending_ = true;
    read_response_delay_ =
        static_cast<unsigned>((statistics_.cycles / 17U) % 3U);
    ++statistics_.read_requests;
  }

  if (write_request_fire) {
    if (write_response_pending_) {
      throw std::runtime_error("more than one DMA write became outstanding");
    }
    const bool touches_count =
        write_address == output_address_ && (write_strobe & 0x03U) != 0U;
    if (touches_count) {
      if (write_strobe != 0x03U || count_request_seen_ ||
          payload_write_requests_ != statistics_.payload_write_responses) {
        protocol_error_ = true;
        throw std::runtime_error(
            "count commit was not a unique transaction after payload ACKs");
      }
      count_request_seen_ = true;
      statistics_.count_request_cycle = statistics_.cycles;
    } else {
      if (count_request_seen_) {
        protocol_error_ = true;
        throw std::runtime_error("payload DMA followed the count commit");
      }
      ++payload_write_requests_;
    }
    write_host_word(write_address, write_data, write_strobe);
    write_response_pending_ = true;
    write_response_is_count_ = touches_count;
    write_response_delay_ =
        static_cast<unsigned>((statistics_.cycles / 19U) % 3U);
    ++statistics_.write_requests;
  }

  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();
}

void HarrisVerilatedBackend::reset() {
  statistics_ = {};
  input_address_ = 0;
  output_address_ = 0;
  output_bytes_ = 0;
  output_ = nullptr;
  read_response_pending_ = false;
  write_response_pending_ = false;
  count_request_seen_ = false;
  protocol_error_ = false;
  payload_write_requests_ = 0;

  dut_.rst_ni = 0;
  dut_.mmio_valid_i = 0;
  dut_.mmio_write_i = 0;
  dut_.mmio_addr_i = 0;
  dut_.mmio_wdata_i = 0;
  dut_.mmio_wstrb_i = 0;
  dut_.dma_rd_rsp_valid_i = 0;
  dut_.dma_rd_rsp_data_i = 0;
  dut_.dma_rd_rsp_resp_i = 0;
  dut_.dma_wr_rsp_valid_i = 0;
  dut_.dma_wr_rsp_resp_i = 0;
  for (unsigned cycle = 0; cycle < 5U; ++cycle) {
    clock_cycle();
  }
  dut_.rst_ni = 1;
  clock_cycle();
}

std::uint32_t HarrisVerilatedBackend::mmio_read(std::uint32_t offset) {
  dut_.mmio_valid_i = 1;
  dut_.mmio_write_i = 0;
  dut_.mmio_addr_i = static_cast<std::uint8_t>(offset);
  dut_.mmio_wdata_i = 0;
  dut_.mmio_wstrb_i = 0;
  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();
  if (!dut_.mmio_ready_o || dut_.mmio_error_o) {
    throw std::runtime_error("MMIO read failed at offset " +
                             std::to_string(offset));
  }
  const std::uint32_t value = dut_.mmio_rdata_o;
  clock_cycle();
  dut_.mmio_valid_i = 0;
  dut_.eval();
  return value;
}

void HarrisVerilatedBackend::mmio_write(std::uint32_t offset,
                                        std::uint32_t value) {
  dut_.mmio_valid_i = 1;
  dut_.mmio_write_i = 1;
  dut_.mmio_addr_i = static_cast<std::uint8_t>(offset);
  dut_.mmio_wdata_i = value;
  dut_.mmio_wstrb_i = 0x0f;
  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();
  if (!dut_.mmio_ready_o || dut_.mmio_error_o) {
    throw std::runtime_error("MMIO write failed at offset " +
                             std::to_string(offset));
  }
  clock_cycle();
  dut_.mmio_valid_i = 0;
  dut_.mmio_write_i = 0;
  dut_.mmio_wstrb_i = 0;
  dut_.eval();
}

int HarrisVerilatedBackend::submit(const harris_accel_request& request) {
  if (request.input == nullptr || request.output == nullptr ||
      request.output_capacity == 0U ||
      request.output_capacity > HARRIS_MAXIMUM_CORNERS) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }
  const auto input = static_cast<std::uint64_t>(
      reinterpret_cast<std::uintptr_t>(request.input));
  const auto output = static_cast<std::uint64_t>(
      reinterpret_cast<std::uintptr_t>(request.output));
  const std::uint64_t output_bytes =
      HARRIS_OUTPUT_LOGICAL_BYTES(request.output_capacity);
  if ((input & 7U) != 0U || (output & 7U) != 0U ||
      input + HARRIS_VGA_INPUT_BYTES < input ||
      output + output_bytes < output ||
      ranges_overlap(input, HARRIS_VGA_INPUT_BYTES, output, output_bytes)) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }
  if (mmio_read(HARRIS_REG_ID) != HARRIS_ACCEL_ID_VALUE ||
      mmio_read(HARRIS_REG_VERSION) != HARRIS_ACCEL_VERSION_VALUE) {
    return HARRIS_DRIVER_INCOMPATIBLE;
  }
  const std::uint32_t required_caps =
      HARRIS_CAP_DMA_ADDR64 | HARRIS_CAP_OUTPUT_UQ10_6 |
      HARRIS_CAP_COUNT_LAST | HARRIS_CAP_FIXED_VGA_U8 |
      HARRIS_CAP_LITTLE_ENDIAN;
  if ((mmio_read(HARRIS_REG_CAPABILITIES) & required_caps) != required_caps) {
    return HARRIS_DRIVER_INCOMPATIBLE;
  }
  const std::uint32_t initial_status = mmio_read(HARRIS_REG_STATUS);
  if ((initial_status & HARRIS_STATUS_BUSY) != 0U ||
      (initial_status & HARRIS_STATUS_QUIESCED) == 0U ||
      read_response_pending_ || write_response_pending_) {
    return HARRIS_DRIVER_BUSY;
  }

  // The RTL accepts sequential commands without a device reset. Keep total
  // elapsed cycles monotonic, but reset every command-scoped protocol marker
  // and statistic before the new buffer becomes visible to the DMA model.
  statistics_.read_requests = 0;
  statistics_.write_requests = 0;
  statistics_.payload_write_responses = 0;
  statistics_.count_request_cycle = 0;
  statistics_.count_response_cycle = 0;
  count_request_seen_ = false;
  protocol_error_ = false;
  payload_write_requests_ = 0;
  read_response_delay_ = 0;
  write_response_delay_ = 0;
  write_response_is_count_ = false;

  input_address_ = input;
  output_address_ = output;
  output_bytes_ = output_bytes;
  output_ = request.output;
  request.output->count = 0;
  std::atomic_thread_fence(std::memory_order_release);

  const auto threshold = static_cast<std::uint64_t>(request.threshold);
  mmio_write(HARRIS_REG_CONTROL, HARRIS_CONTROL_CLEAR_FLAGS);
  mmio_write(HARRIS_REG_COMMAND_ID, request.command_id);
  mmio_write(HARRIS_REG_INPUT_ADDR_LO, static_cast<std::uint32_t>(input));
  mmio_write(HARRIS_REG_INPUT_ADDR_HI,
             static_cast<std::uint32_t>(input >> 32U));
  mmio_write(HARRIS_REG_OUTPUT_ADDR_LO, static_cast<std::uint32_t>(output));
  mmio_write(HARRIS_REG_OUTPUT_ADDR_HI,
             static_cast<std::uint32_t>(output >> 32U));
  mmio_write(HARRIS_REG_OUTPUT_CAPACITY, request.output_capacity);
  mmio_write(HARRIS_REG_THRESHOLD_LO,
             static_cast<std::uint32_t>(threshold));
  mmio_write(HARRIS_REG_THRESHOLD_HI,
             static_cast<std::uint32_t>(threshold >> 32U));
  mmio_write(HARRIS_REG_IMAGE_GEOMETRY, HARRIS_GEOMETRY_VALUE);
  mmio_write(HARRIS_REG_CONTROL, HARRIS_CONTROL_START);
  return HARRIS_DRIVER_OK;
}

int HarrisVerilatedBackend::wait(std::uint64_t cycle_limit,
                                  harris_accel_result& result) {
  const std::uint64_t deadline = statistics_.cycles + cycle_limit;
  while (statistics_.cycles < deadline) {
    const std::uint32_t status = mmio_read(HARRIS_REG_STATUS);
    if ((status & HARRIS_STATUS_BUSY) != 0U ||
        (status & HARRIS_STATUS_DONE) == 0U ||
        (status & HARRIS_STATUS_QUIESCED) == 0U) {
      continue;
    }
    result.command_id = static_cast<std::uint16_t>(
        mmio_read(HARRIS_REG_COMPLETED_COMMAND));
    result.status = status;
    result.error_code = mmio_read(HARRIS_REG_LAST_ERROR);
    result.points_written = mmio_read(HARRIS_REG_POINTS_WRITTEN);
    result.bytes_read = mmio_read(HARRIS_REG_BYTES_READ);
    result.bytes_written = mmio_read(HARRIS_REG_BYTES_WRITTEN);
    if ((status & HARRIS_STATUS_ABORTED) != 0U) {
      return HARRIS_DRIVER_ABORTED;
    }
    if ((status & HARRIS_STATUS_ERROR) != 0U) {
      return HARRIS_DRIVER_ACCELERATOR_ERROR;
    }
    return 1;
  }
  return HARRIS_DRIVER_TIMEOUT;
}

int HarrisVerilatedBackend::collect(const harris_accel_request& request,
                                     harris_accel_result& result) {
  const std::uint32_t status = mmio_read(HARRIS_REG_STATUS);
  if ((status & HARRIS_STATUS_BUSY) != 0U ||
      (status & HARRIS_STATUS_DONE) == 0U ||
      (status & HARRIS_STATUS_QUIESCED) == 0U) {
    return HARRIS_DRIVER_BUSY;
  }
  result.status = status;
  result.command_id = static_cast<std::uint16_t>(
      mmio_read(HARRIS_REG_COMPLETED_COMMAND));
  result.error_code = mmio_read(HARRIS_REG_LAST_ERROR);
  result.points_written = mmio_read(HARRIS_REG_POINTS_WRITTEN);
  result.bytes_read = mmio_read(HARRIS_REG_BYTES_READ);
  result.bytes_written = mmio_read(HARRIS_REG_BYTES_WRITTEN);
  if (result.command_id != request.command_id) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  if ((status & HARRIS_STATUS_ABORTED) != 0U) {
    return HARRIS_DRIVER_ABORTED;
  }
  if ((status & HARRIS_STATUS_ERROR) != 0U || protocol_error_) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  std::atomic_thread_fence(std::memory_order_acquire);
  if (request.output->count > request.output_capacity) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  return HARRIS_DRIVER_OK;
}

void HarrisVerilatedBackend::abort() {
  mmio_write(HARRIS_REG_CONTROL, HARRIS_CONTROL_ABORT);
}

void HarrisVerilatedBackend::irq_enable(std::uint32_t mask) {
  mmio_write(HARRIS_REG_IRQ_ENABLE,
             mask & (HARRIS_IRQ_DONE | HARRIS_IRQ_ERROR |
                     HARRIS_IRQ_ABORTED));
}

void HarrisVerilatedBackend::irq_ack(std::uint32_t mask) {
  mmio_write(HARRIS_REG_IRQ_STATUS,
             mask & (HARRIS_IRQ_DONE | HARRIS_IRQ_ERROR |
                     HARRIS_IRQ_ABORTED));
}

bool HarrisVerilatedBackend::irq_asserted() {
  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();
  return dut_.irq_o;
}

bool HarrisVerilatedBackend::dma_quiescent() {
  dut_.clk_i = 0;
  drive_dma_inputs();
  dut_.eval();
  return !read_response_pending_ && !write_response_pending_ &&
         !dut_.dma_rd_req_valid_o && !dut_.dma_wr_req_valid_o &&
         !dut_.dma_rd_rsp_valid_i && !dut_.dma_wr_rsp_valid_i;
}

bool HarrisVerilatedBackend::count_was_last() const {
  return !protocol_error_ && count_request_seen_ &&
         statistics_.count_request_cycle != 0U &&
         statistics_.count_response_cycle > statistics_.count_request_cycle &&
         payload_write_requests_ == statistics_.payload_write_responses &&
         statistics_.write_requests == payload_write_requests_ + 1U;
}

void HarrisVerilatedBackend::step() {
  clock_cycle();
}
