module harris_subpixel_core (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         clear,

  input  logic         candidate_valid,
  output logic         candidate_ready,
  input  logic [255:0] candidate_data,

  output logic         point_valid,
  input  logic         point_ready,
  output logic [15:0]  point_x_uq10p6,
  output logic [15:0]  point_y_uq10p6,
  output logic [15:0]  point_command_id,
  output logic         idle
);
  import harris_candidate_pkg::*;

  logic divider_busy;
  logic round_pending;
  logic [2:0] iteration;

  logic [15:0] coordinate_x;
  logic [15:0] coordinate_y;
  logic [15:0] command_id;
  logic negative_x;
  logic negative_y;
  logic [53:0] denominator_x;
  logic [53:0] denominator_y;
  logic [54:0] remainder_x;
  logic [54:0] remainder_y;
  logic [6:0] quotient_x;
  logic [6:0] quotient_y;

  logic [54:0] shifted_remainder_x;
  logic [54:0] shifted_remainder_y;
  logic subtract_x;
  logic subtract_y;
  logic [54:0] next_remainder_x;
  logic [54:0] next_remainder_y;
  logic [6:0] next_quotient_x;
  logic [6:0] next_quotient_y;
  logic output_slot_available;

  assign shifted_remainder_x = remainder_x << 1;
  assign shifted_remainder_y = remainder_y << 1;
  assign subtract_x = (denominator_x != 0) &&
                      (shifted_remainder_x >= {1'b0, denominator_x});
  assign subtract_y = (denominator_y != 0) &&
                      (shifted_remainder_y >= {1'b0, denominator_y});
  assign next_remainder_x = subtract_x
      ? shifted_remainder_x - {1'b0, denominator_x}
      : shifted_remainder_x;
  assign next_remainder_y = subtract_y
      ? shifted_remainder_y - {1'b0, denominator_y}
      : shifted_remainder_y;
  assign next_quotient_x = {quotient_x[5:0], subtract_x};
  assign next_quotient_y = {quotient_y[5:0], subtract_y};

  // An output slot is reserved for the whole divide.  The completed result is
  // published on the round edge while a new candidate is accepted, making the
  // implemented acceptance interval exactly the scheduled seven cycles.
  assign output_slot_available = !point_valid || point_ready;
  assign candidate_ready = !divider_busy && output_slot_available;
  assign idle = !divider_busy && !round_pending && !point_valid;

  function automatic logic [6:0] rounded_magnitude(
      input logic [6:0] quotient,
      input logic [54:0] remainder,
      input logic [53:0] denominator
  );
    logic [7:0] rounded;
    begin
      if (denominator == 0) begin
        rounded = 0;
      end else begin
        rounded = {1'b0, quotient};
        if ((remainder << 1) >= {1'b0, denominator}) begin
          rounded = rounded + 1'b1;
        end
      end
      rounded_magnitude = (rounded > 64) ? 7'd64 : rounded[6:0];
    end
  endfunction

  function automatic logic [15:0] serialize_uq10p6(
      input logic [15:0] coordinate,
      input logic [6:0] magnitude_q7,
      input logic negative
  );
    logic signed [23:0] base_q7;
    logic signed [23:0] adjusted_q7;
    logic signed [23:0] rounded_q6;
    begin
      base_q7 = $signed({1'b0, coordinate, 7'b0});
      adjusted_q7 = negative
          ? base_q7 - $signed({17'b0, magnitude_q7})
          : base_q7 + $signed({17'b0, magnitude_q7});
      rounded_q6 = (adjusted_q7 + 1) >>> 1;
      serialize_uq10p6 = rounded_q6[15:0];
    end
  endfunction

  always_ff @(posedge clk) begin
    if (!rst_n || clear) begin
      divider_busy <= 1'b0;
      round_pending <= 1'b0;
      iteration <= '0;
      coordinate_x <= '0;
      coordinate_y <= '0;
      command_id <= '0;
      negative_x <= 1'b0;
      negative_y <= 1'b0;
      denominator_x <= '0;
      denominator_y <= '0;
      remainder_x <= '0;
      remainder_y <= '0;
      quotient_x <= '0;
      quotient_y <= '0;
      point_valid <= 1'b0;
      point_x_uq10p6 <= '0;
      point_y_uq10p6 <= '0;
      point_command_id <= '0;
    end else begin
      if (point_valid && point_ready) begin
        point_valid <= 1'b0;
      end

      // This block is deliberately independent of candidate acceptance.  NBA
      // right-hand sides still observe the completed candidate while the load
      // below installs the next one on the same edge.
      if (round_pending && output_slot_available) begin
        point_x_uq10p6 <= serialize_uq10p6(
            coordinate_x,
            rounded_magnitude(quotient_x, remainder_x, denominator_x),
            negative_x);
        point_y_uq10p6 <= serialize_uq10p6(
            coordinate_y,
            rounded_magnitude(quotient_y, remainder_y, denominator_y),
            negative_y);
        point_command_id <= command_id;
        point_valid <= 1'b1;
        round_pending <= 1'b0;
      end

      if (candidate_valid && candidate_ready) begin
        coordinate_x <= {6'b0, candidate_data[X_MSB:X_LSB]};
        coordinate_y <= {7'b0, candidate_data[Y_MSB:Y_LSB]};
        command_id <= candidate_data[COMMAND_MSB:COMMAND_LSB];
        negative_x <= candidate_data[X_NEG_BIT];
        negative_y <= candidate_data[Y_NEG_BIT];
        denominator_x <= candidate_data[X_DEN_MSB:X_DEN_LSB];
        denominator_y <= candidate_data[Y_DEN_MSB:Y_DEN_LSB];
        remainder_x <= {1'b0, candidate_data[X_NUM_MSB:X_NUM_LSB]};
        remainder_y <= {1'b0, candidate_data[Y_NUM_MSB:Y_NUM_LSB]};
        quotient_x <= '0;
        quotient_y <= '0;
        iteration <= '0;
        divider_busy <= 1'b1;
      end else if (divider_busy) begin
        remainder_x <= next_remainder_x;
        remainder_y <= next_remainder_y;
        quotient_x <= next_quotient_x;
        quotient_y <= next_quotient_y;
        if (iteration == 3'd5) begin
          divider_busy <= 1'b0;
          round_pending <= 1'b1;
        end else begin
          iteration <= iteration + 1'b1;
        end
      end
    end
  end

`ifndef SYNTHESIS
  logic point_stalled_q;
  logic [15:0] stalled_x_q;
  logic [15:0] stalled_y_q;
  logic [15:0] stalled_command_q;

  always_ff @(posedge clk) begin
    if (!rst_n || clear) begin
      point_stalled_q <= 1'b0;
      stalled_x_q <= '0;
      stalled_y_q <= '0;
      stalled_command_q <= '0;
    end else begin
      if (candidate_valid && candidate_ready) begin
        assert (candidate_data[RESERVED_MSB:RESERVED_LSB] == 0);
        assert (candidate_data[X_NUM_MSB:X_NUM_LSB] <=
                candidate_data[X_DEN_MSB:X_DEN_LSB]);
        assert (candidate_data[Y_NUM_MSB:Y_NUM_LSB] <=
                candidate_data[Y_DEN_MSB:Y_DEN_LSB]);
      end
      // Check a hold that began on the preceding edge. Testing point_valid
      // directly here also observes the edge which first publishes a result,
      // when a payload change is both legal and required.
      if (point_stalled_q) begin
        assert (point_valid);
        assert (point_x_uq10p6 == stalled_x_q);
        assert (point_y_uq10p6 == stalled_y_q);
        assert (point_command_id == stalled_command_q);
      end
      point_stalled_q <= point_valid && !point_ready;
      stalled_x_q <= point_x_uq10p6;
      stalled_y_q <= point_y_uq10p6;
      stalled_command_q <= point_command_id;
    end
  end
`endif
endmodule
