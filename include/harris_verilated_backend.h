#ifndef HARRIS_VERILATED_BACKEND_H_
#define HARRIS_VERILATED_BACKEND_H_

#include <cstddef>
#include <cstdint>

#include "harris_accel.h"

class Vharris_accel_top;

// Cycle-accurate CPU/platform adapter used by the Verilator integration test.
// It performs the same register sequence as the bare-metal C driver and acts
// as a tiny coherent host-memory DMA fabric for the bus-neutral RTL ports.
class HarrisVerilatedBackend {
 public:
  struct Statistics {
    std::uint64_t cycles = 0;
    std::uint64_t read_requests = 0;
    std::uint64_t write_requests = 0;
    std::uint64_t payload_write_responses = 0;
    std::uint64_t count_request_cycle = 0;
    std::uint64_t count_response_cycle = 0;
  };

  explicit HarrisVerilatedBackend(Vharris_accel_top& dut);

  void reset();
  int submit(const harris_accel_request& request);
  int wait(std::uint64_t cycle_limit, harris_accel_result& result);
  int collect(const harris_accel_request& request,
              harris_accel_result& result);

  void abort();
  void irq_enable(std::uint32_t mask);
  void irq_ack(std::uint32_t mask);
  bool irq_asserted();
  bool dma_quiescent();
  bool count_was_last() const;
  // Verification observability for synchronizing directed protocol races.
  // step() advances one clock without issuing MMIO traffic.
  void step();
  bool read_response_in_flight() const { return read_response_pending_; }
  unsigned read_response_delay_cycles() const {
    return read_response_delay_;
  }
  const Statistics& statistics() const { return statistics_; }

 private:
  std::uint32_t mmio_read(std::uint32_t offset);
  void mmio_write(std::uint32_t offset, std::uint32_t value);
  void clock_cycle();
  void drive_dma_inputs();
  std::uint64_t read_host_word(std::uint64_t address) const;
  void write_host_word(std::uint64_t address, std::uint64_t data,
                       std::uint8_t strobe);
  bool host_read_valid(std::uint64_t address) const;
  bool host_write_valid(std::uint64_t address, std::uint8_t strobe) const;

  Vharris_accel_top& dut_;
  Statistics statistics_{};

  std::uint64_t input_address_ = 0;
  std::uint64_t output_address_ = 0;
  std::uint64_t output_bytes_ = 0;
  harris_output* output_ = nullptr;

  bool read_response_pending_ = false;
  std::uint64_t read_response_data_ = 0;
  unsigned read_response_delay_ = 0;

  bool write_response_pending_ = false;
  bool write_response_is_count_ = false;
  unsigned write_response_delay_ = 0;

  bool count_request_seen_ = false;
  bool protocol_error_ = false;
  std::uint64_t payload_write_requests_ = 0;
};

#endif  // HARRIS_VERILATED_BACKEND_H_
