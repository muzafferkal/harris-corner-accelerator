#include "harris_stream_model.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <limits>

namespace harris {
namespace {

template <typename T>
void shift_two(std::array<T, 2>& taps, const T& value,
               bool first_column) {
  if (first_column) {
    taps[0] = T{};
    taps[1] = value;
  } else {
    taps[0] = taps[1];
    taps[1] = value;
  }
}

template <typename T>
void shift_four(std::array<T, 4>& taps, const T& value,
                bool first_column) {
  if (first_column) {
    taps = {T{}, T{}, T{}, value};
  } else {
    taps[0] = taps[1];
    taps[1] = taps[2];
    taps[2] = taps[3];
    taps[3] = value;
  }
}

std::uint64_t difference(std::int64_t high, std::int64_t low) {
  return static_cast<std::uint64_t>(high - low);
}

}  // namespace

void HarrisStreamModel::reset() {
  active_ = false;
  accepting_pixels_ = false;
  scan_finished_ = false;
  threshold_ = 0;
  command_id_ = 0;
  input_x_ = 0;
  input_y_ = 0;
  cycles_ = 0;
  stalls_ = 0;
  pixel_taps_ = {};
  product_taps_ = {};
  response_taps_ = {};
  gradient_ = {};
  gradient_delay_ = {};
  product_ = {};
  tensor_ = {};
  multiply_ = {};
  response_ = {};
  decision_ = {};
  candidates_.clear();
  divider_busy_ = false;
  divider_cycles_left_ = 0;
  round_pending_ = false;
  divider_x_ = 0;
  divider_y_ = 0;
  divider_command_id_ = 0;
  point_valid_ = false;
  point_x_ = 0;
  point_y_ = 0;
  point_command_id_ = 0;
  candidate_enqueued_ = false;
  candidate_accepted_ = false;
  point_published_ = false;
  input_accepted_ = false;
}

bool HarrisStreamModel::start(std::int64_t threshold,
                              std::uint16_t command_id) {
  if (active_ || !drained()) {
    return false;
  }
  pixel_taps_ = {};
  product_taps_ = {};
  response_taps_ = {};
  gradient_ = {};
  gradient_delay_ = {};
  product_ = {};
  tensor_ = {};
  multiply_ = {};
  response_ = {};
  decision_ = {};
  candidates_.clear();
  divider_busy_ = false;
  divider_cycles_left_ = 0;
  round_pending_ = false;
  divider_x_ = 0;
  divider_y_ = 0;
  divider_command_id_ = 0;
  point_valid_ = false;
  point_x_ = 0;
  point_y_ = 0;
  point_command_id_ = 0;
  candidate_enqueued_ = false;
  candidate_accepted_ = false;
  point_published_ = false;
  input_accepted_ = false;
  active_ = true;
  accepting_pixels_ = true;
  scan_finished_ = false;
  threshold_ = threshold;
  command_id_ = command_id;
  input_x_ = 0;
  input_y_ = 0;
  cycles_ = 0;
  stalls_ = 0;
  return true;
}

void HarrisStreamModel::abort() {
  reset();
}

bool HarrisStreamModel::input_ready() const {
  const bool decision_can_advance =
      !decision_.valid || !decision_.corner ||
      candidates_.size() < kCandidateFifoDepth;
  return active_ && accepting_pixels_ && decision_can_advance;
}

bool HarrisStreamModel::drained() const {
  return (!active_ || scan_finished_) && candidates_.empty() && !divider_busy_ &&
         !round_pending_ && !point_valid_;
}

HarrisStreamModel::Candidate HarrisStreamModel::make_candidate(
    std::uint16_t x, std::uint16_t y, std::int64_t center,
    std::int64_t left, std::int64_t right, std::int64_t up,
    std::int64_t down, std::uint16_t command_id) {
  const std::uint64_t ax = difference(center, left);
  const std::uint64_t bx = difference(center, right);
  const std::uint64_t ay = difference(center, up);
  const std::uint64_t by = difference(center, down);
  Candidate candidate{};
  candidate.x = x;
  candidate.y = y;
  candidate.x_negative = ax < bx;
  candidate.x_numerator = ax < bx ? bx - ax : ax - bx;
  candidate.x_denominator = ax + bx;
  candidate.y_negative = ay < by;
  candidate.y_numerator = ay < by ? by - ay : ay - by;
  candidate.y_denominator = ay + by;
  candidate.command_id = command_id;
  return candidate;
}

std::uint16_t HarrisStreamModel::interpolate(std::uint16_t coordinate,
                                             std::uint64_t numerator,
                                             std::uint64_t denominator,
                                             bool negative) {
  std::uint64_t magnitude_q7 = 0;
  if (denominator != 0U) {
    magnitude_q7 =
        (numerator * 64U + denominator / 2U) / denominator;
  }
  magnitude_q7 = std::min<std::uint64_t>(magnitude_q7, 64U);
  const std::int32_t base_q7 = static_cast<std::int32_t>(coordinate) * 128;
  const std::int32_t coordinate_q7 =
      negative ? base_q7 - static_cast<std::int32_t>(magnitude_q7)
               : base_q7 + static_cast<std::int32_t>(magnitude_q7);
  return static_cast<std::uint16_t>((coordinate_q7 + 1) / 2);
}

void HarrisStreamModel::clock(bool input_valid, std::uint8_t pixel,
                              bool point_ready) {
  candidate_enqueued_ = false;
  candidate_accepted_ = false;
  point_published_ = false;
  input_accepted_ = false;

  if (active_) {
    ++cycles_;
  }

  // Ready/valid decisions use state visible immediately before this edge.
  // In particular, a full FIFO cannot accept a scan token on the same edge
  // that its head is popped: the RTL FIFO's in_ready is simply !full.
  const bool output_slot_available = !point_valid_ || point_ready;
  const bool fifo_empty = candidates_.empty();
  const bool fifo_full = candidates_.size() == kCandidateFifoDepth;
  const bool divider_ready = !divider_busy_ && output_slot_available;
  const bool candidate_transfer = !fifo_empty && divider_ready;
  Candidate accepted_candidate{};
  if (candidate_transfer) {
    accepted_candidate = candidates_.front();
  }
  const bool advance =
      !decision_.valid || !decision_.corner || !fifo_full;
  const bool input_transfer =
      input_valid && active_ && accepting_pixels_ && advance;

  const bool point_transfer = point_valid_ && point_ready;
  if (point_transfer) {
    point_valid_ = false;
  }

  // RTL dedicates an edge after the sixth radix-2 iteration to rounding and
  // publication.  That edge can also accept the next candidate, yielding the
  // scheduled seven-cycle latency and seven-cycle initiation interval.
  if (round_pending_ && output_slot_available) {
    point_x_ = divider_x_;
    point_y_ = divider_y_;
    point_command_id_ = divider_command_id_;
    point_valid_ = true;
    round_pending_ = false;
    point_published_ = true;
  }

  if (candidate_transfer) {
    candidates_.pop_front();
    divider_x_ = interpolate(accepted_candidate.x,
                             accepted_candidate.x_numerator,
                             accepted_candidate.x_denominator,
                             accepted_candidate.x_negative);
    divider_y_ = interpolate(accepted_candidate.y,
                             accepted_candidate.y_numerator,
                             accepted_candidate.y_denominator,
                             accepted_candidate.y_negative);
    divider_command_id_ = accepted_candidate.command_id;
    divider_busy_ = true;
    divider_cycles_left_ = 6;
    candidate_accepted_ = true;
  } else if (divider_busy_) {
    if (divider_cycles_left_ > 1U) {
      --divider_cycles_left_;
    } else {
      divider_cycles_left_ = 0;
      divider_busy_ = false;
      round_pending_ = true;
    }
  }
  if (!advance) {
    ++stalls_;
    return;
  }

  if (decision_.valid) {
    if (decision_.corner) {
      candidates_.push_back(decision_.candidate);
      candidate_enqueued_ = true;
    }
    if (decision_.last) {
      scan_finished_ = true;
    }
  }

  DecisionToken next_decision{};
  if (response_.valid) {
    const std::size_t column = response_.x - 2U;
    const std::size_t current = response_.y % 5U;
    const std::array<std::size_t, 5> banks = {
        (response_.y + 1U) % 5U, (response_.y + 2U) % 5U,
        (response_.y + 3U) % 5U, (response_.y + 4U) % 5U, current};
    std::array<std::int64_t, 5> values{};
    for (std::size_t row = 0; row < 4; ++row) {
      values[row] = response_rows_[banks[row]][column];
    }
    values[4] = response_.response;
    response_rows_[current][column] = response_.response;

    if (response_.x >= 6U && response_.y >= 6U) {
      const std::int64_t center = response_taps_[2][2];
      bool corner = center > threshold_;
      for (std::size_t row = 0; row < 5 && corner; ++row) {
        for (std::size_t col = 0; col < 5; ++col) {
          if (row == 2U && col == 2U) {
            continue;
          }
          const std::int64_t neighbor =
              col < 4U ? response_taps_[row][col] : values[row];
          const bool earlier = row < 2U || (row == 2U && col < 2U);
          if ((earlier && neighbor >= center) ||
              (!earlier && neighbor > center)) {
            corner = false;
            break;
          }
        }
      }
      next_decision.valid = true;
      next_decision.corner = corner;
      next_decision.last = response_.x == 637U && response_.y == 477U;
      if (corner) {
        next_decision.candidate = make_candidate(
            static_cast<std::uint16_t>(response_.x - 2U),
            static_cast<std::uint16_t>(response_.y - 2U), center,
            response_taps_[2][1], response_taps_[2][3],
            response_taps_[1][2], response_taps_[3][2], command_id_);
      }
    }
    for (std::size_t row = 0; row < 5; ++row) {
      shift_four(response_taps_[row], values[row], response_.x == 2U);
    }
  }

  ResponseToken next_response{};
  if (multiply_.valid) {
    const std::int64_t determinant =
        static_cast<std::int64_t>(multiply_.sxx_syy) -
        static_cast<std::int64_t>(multiply_.sxy_squared);
    const std::uint64_t k_term =
        (41U * multiply_.trace_squared + 512U) >> 10U;
    next_response = {true, multiply_.x, multiply_.y,
                     determinant - static_cast<std::int64_t>(k_term)};
  }

  MultiplyToken next_multiply{};
  if (tensor_.valid) {
    const std::uint64_t trace =
        static_cast<std::uint64_t>(tensor_.sxx) + tensor_.syy;
    const std::int64_t sxy = tensor_.sxy;
    next_multiply.valid = true;
    next_multiply.x = tensor_.x;
    next_multiply.y = tensor_.y;
    next_multiply.sxx_syy =
        static_cast<std::uint64_t>(tensor_.sxx) * tensor_.syy;
    next_multiply.sxy_squared =
        static_cast<std::uint64_t>(sxy * sxy);
    next_multiply.trace_squared = trace * trace;
  }

  TensorToken next_tensor{};
  if (product_.valid) {
    const std::size_t column = product_.x - 1U;
    const std::size_t current = product_.y % 3U;
    const std::array<std::size_t, 3> banks = {
        (product_.y + 1U) % 3U, (product_.y + 2U) % 3U, current};
    const ProductCell current_cell{product_.xx, product_.yy, product_.xy};
    std::array<ProductCell, 3> values = {
        product_rows_[banks[0]][column], product_rows_[banks[1]][column],
        current_cell};
    product_rows_[current][column] = current_cell;
    if (product_.x >= 3U && product_.y >= 3U) {
      std::uint32_t sxx = 0;
      std::uint32_t syy = 0;
      std::int32_t sxy = 0;
      for (std::size_t row = 0; row < 3; ++row) {
        sxx += product_taps_[row][0].xx + product_taps_[row][1].xx +
               values[row].xx;
        syy += product_taps_[row][0].yy + product_taps_[row][1].yy +
               values[row].yy;
        sxy += product_taps_[row][0].xy + product_taps_[row][1].xy +
               values[row].xy;
      }
      next_tensor = {true,
                     static_cast<std::uint16_t>(product_.x - 1U),
                     static_cast<std::uint16_t>(product_.y - 1U),
                     sxx, syy, sxy};
    }
    for (std::size_t row = 0; row < 3; ++row) {
      shift_two(product_taps_[row], values[row], product_.x == 1U);
    }
  }

  ProductToken next_product{};
  if (gradient_delay_.back().valid) {
    const GradToken& delayed_gradient = gradient_delay_.back();
    const std::int32_t gx = delayed_gradient.gx;
    const std::int32_t gy = delayed_gradient.gy;
    next_product = {
        true, delayed_gradient.x, delayed_gradient.y,
        static_cast<std::uint32_t>(gx * gx),
        static_cast<std::uint32_t>(gy * gy), gx * gy};
  }

  GradToken next_gradient{};
  if (input_transfer) {
    input_accepted_ = true;
    const std::size_t current = input_y_ % 3U;
    const std::array<std::size_t, 3> banks = {
        (input_y_ + 1U) % 3U, (input_y_ + 2U) % 3U, current};
    const std::array<std::uint8_t, 3> values = {
        pixel_rows_[banks[0]][input_x_], pixel_rows_[banks[1]][input_x_],
        pixel};
    pixel_rows_[current][input_x_] = pixel;
    if (input_x_ >= 2U && input_y_ >= 2U) {
      const std::int16_t gx = static_cast<std::int16_t>(
          -static_cast<std::int16_t>(pixel_taps_[0][0]) + values[0] -
          2 * static_cast<std::int16_t>(pixel_taps_[1][0]) +
          2 * static_cast<std::int16_t>(values[1]) -
          static_cast<std::int16_t>(pixel_taps_[2][0]) + values[2]);
      const std::int16_t gy = static_cast<std::int16_t>(
          -static_cast<std::int16_t>(pixel_taps_[0][0]) -
          2 * static_cast<std::int16_t>(pixel_taps_[0][1]) - values[0] +
          static_cast<std::int16_t>(pixel_taps_[2][0]) +
          2 * static_cast<std::int16_t>(pixel_taps_[2][1]) + values[2]);
      next_gradient = {true,
                       static_cast<std::uint16_t>(input_x_ - 1U),
                       static_cast<std::uint16_t>(input_y_ - 1U), gx, gy};
    }
    for (std::size_t row = 0; row < 3; ++row) {
      shift_two(pixel_taps_[row], values[row], input_x_ == 0U);
    }
    if (input_x_ + 1U == kImageWidth) {
      input_x_ = 0;
      if (input_y_ + 1U == kImageHeight) {
        accepting_pixels_ = false;
      } else {
        ++input_y_;
      }
    } else {
      ++input_x_;
    }
  }

  decision_ = next_decision;
  response_ = next_response;
  multiply_ = next_multiply;
  tensor_ = next_tensor;
  product_ = next_product;
  for (std::size_t stage = gradient_delay_.size() - 1U; stage > 0U;
       --stage) {
    gradient_delay_[stage] = gradient_delay_[stage - 1U];
  }
  gradient_delay_[0] = gradient_;
  gradient_ = next_gradient;

  if (drained()) {
    active_ = false;
  }
}

}  // namespace harris
