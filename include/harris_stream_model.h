#ifndef HARRIS_STREAM_MODEL_H_
#define HARRIS_STREAM_MODEL_H_

#include <array>
#include <cstddef>
#include <cstdint>
#include <deque>

#include "harris_types.h"

namespace harris {

// Clock-by-clock, bus-neutral model of the generated streaming core. A cycle
// samples inputs with clock(), then exposes the next-cycle outputs through the
// accessors. The model uses the actor boundaries in ir/harris-composition.json.
class HarrisStreamModel {
 public:
  static constexpr std::size_t kCandidateFifoDepth = 256;

  void reset();
  bool start(std::int64_t threshold, std::uint16_t command_id = 0);
  void abort();

  [[nodiscard]] bool input_ready() const;
  [[nodiscard]] bool point_valid() const { return point_valid_; }
  [[nodiscard]] std::uint16_t point_x() const { return point_x_; }
  [[nodiscard]] std::uint16_t point_y() const { return point_y_; }
  [[nodiscard]] std::uint16_t point_command_id() const {
    return point_command_id_;
  }
  [[nodiscard]] std::size_t candidate_occupancy() const {
    return candidates_.size();
  }
  // Pulses describing the edge most recently applied by clock().  These make
  // ready/valid latency and FIFO boundary behavior directly observable in
  // timing-accuracy tests without exposing mutable implementation state.
  [[nodiscard]] bool candidate_enqueued() const {
    return candidate_enqueued_;
  }
  [[nodiscard]] bool candidate_accepted() const {
    return candidate_accepted_;
  }
  [[nodiscard]] bool point_published() const { return point_published_; }
  [[nodiscard]] bool input_accepted() const { return input_accepted_; }
  [[nodiscard]] bool scan_finished() const { return scan_finished_; }
  [[nodiscard]] bool drained() const;
  [[nodiscard]] bool idle() const { return !active_ && drained(); }
  [[nodiscard]] std::uint64_t cycles() const { return cycles_; }
  [[nodiscard]] std::uint32_t stalls() const { return stalls_; }

  void clock(bool input_valid, std::uint8_t pixel, bool point_ready);

 private:
  struct GradToken {
    bool valid = false;
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::int16_t gx = 0;
    std::int16_t gy = 0;
  };
  struct ProductToken {
    bool valid = false;
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::uint32_t xx = 0;
    std::uint32_t yy = 0;
    std::int32_t xy = 0;
  };
  struct TensorToken {
    bool valid = false;
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::uint32_t sxx = 0;
    std::uint32_t syy = 0;
    std::int32_t sxy = 0;
  };
  struct MultiplyToken {
    bool valid = false;
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::uint64_t sxx_syy = 0;
    std::uint64_t sxy_squared = 0;
    std::uint64_t trace_squared = 0;
  };
  struct ResponseToken {
    bool valid = false;
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::int64_t response = 0;
  };
  struct Candidate {
    std::uint16_t x = 0;
    std::uint16_t y = 0;
    std::uint64_t x_numerator = 0;
    std::uint64_t x_denominator = 1;
    bool x_negative = false;
    std::uint64_t y_numerator = 0;
    std::uint64_t y_denominator = 1;
    bool y_negative = false;
    std::uint16_t command_id = 0;
  };
  struct DecisionToken {
    bool valid = false;
    bool corner = false;
    bool last = false;
    Candidate candidate{};
  };
  struct ProductCell {
    std::uint32_t xx = 0;
    std::uint32_t yy = 0;
    std::int32_t xy = 0;
  };

  static Candidate make_candidate(std::uint16_t x, std::uint16_t y,
                                  std::int64_t center,
                                  std::int64_t left,
                                  std::int64_t right,
                                  std::int64_t up,
                                  std::int64_t down,
                                  std::uint16_t command_id);
  static std::uint16_t interpolate(std::uint16_t coordinate,
                                   std::uint64_t numerator,
                                   std::uint64_t denominator,
                                   bool negative);

  bool active_ = false;
  bool accepting_pixels_ = false;
  bool scan_finished_ = false;
  std::int64_t threshold_ = 0;
  std::uint16_t command_id_ = 0;
  std::uint16_t input_x_ = 0;
  std::uint16_t input_y_ = 0;
  std::uint64_t cycles_ = 0;
  std::uint32_t stalls_ = 0;

  std::array<std::array<std::uint8_t, kImageWidth>, 3> pixel_rows_{};
  std::array<std::array<std::uint8_t, 2>, 3> pixel_taps_{};
  std::array<std::array<ProductCell, kImageWidth - 2>, 3> product_rows_{};
  std::array<std::array<ProductCell, 2>, 3> product_taps_{};
  std::array<std::array<std::int64_t, kImageWidth - 4>, 5> response_rows_{};
  std::array<std::array<std::int64_t, 4>, 5> response_taps_{};

  GradToken gradient_{};
  // Fourteen explicit elastic timing stages plus the six functional stages
  // below give the schedule's 20-cycle input-to-candidate-publish latency.
  std::array<GradToken, 14> gradient_delay_{};
  ProductToken product_{};
  TensorToken tensor_{};
  MultiplyToken multiply_{};
  ResponseToken response_{};
  DecisionToken decision_{};

  std::deque<Candidate> candidates_;
  bool divider_busy_ = false;
  std::uint8_t divider_cycles_left_ = 0;
  bool round_pending_ = false;
  std::uint16_t divider_x_ = 0;
  std::uint16_t divider_y_ = 0;
  std::uint16_t divider_command_id_ = 0;
  bool point_valid_ = false;
  std::uint16_t point_x_ = 0;
  std::uint16_t point_y_ = 0;
  std::uint16_t point_command_id_ = 0;

  bool candidate_enqueued_ = false;
  bool candidate_accepted_ = false;
  bool point_published_ = false;
  bool input_accepted_ = false;
};

}  // namespace harris

#endif  // HARRIS_STREAM_MODEL_H_
