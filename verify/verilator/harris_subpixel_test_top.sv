module harris_subpixel_test_top (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        clear,
  input  logic        candidate_valid,
  output logic        candidate_ready,
  input  logic [9:0]  candidate_x,
  input  logic [8:0]  candidate_y,
  input  logic [53:0] candidate_x_numerator,
  input  logic [53:0] candidate_x_denominator,
  input  logic        candidate_x_negative,
  input  logic [53:0] candidate_y_numerator,
  input  logic [53:0] candidate_y_denominator,
  input  logic        candidate_y_negative,
  input  logic [15:0] candidate_command_id,
  output logic        point_valid,
  input  logic        point_ready,
  output logic [15:0] point_x_uq10p6,
  output logic [15:0] point_y_uq10p6,
  output logic [15:0] point_command_id,
  output logic        idle
);
  import harris_candidate_pkg::*;
  logic [255:0] packed_candidate;

  always_comb begin
    packed_candidate = '0;
    packed_candidate[X_MSB:X_LSB] = candidate_x;
    packed_candidate[Y_MSB:Y_LSB] = candidate_y;
    packed_candidate[X_NUM_MSB:X_NUM_LSB] = candidate_x_numerator;
    packed_candidate[X_DEN_MSB:X_DEN_LSB] = candidate_x_denominator;
    packed_candidate[X_NEG_BIT] = candidate_x_negative;
    packed_candidate[Y_NUM_MSB:Y_NUM_LSB] = candidate_y_numerator;
    packed_candidate[Y_DEN_MSB:Y_DEN_LSB] = candidate_y_denominator;
    packed_candidate[Y_NEG_BIT] = candidate_y_negative;
    packed_candidate[COMMAND_MSB:COMMAND_LSB] = candidate_command_id;
  end

  harris_subpixel_core u_subpixel (
    .clk,
    .rst_n,
    .clear,
    .candidate_valid,
    .candidate_ready,
    .candidate_data(packed_candidate),
    .point_valid,
    .point_ready,
    .point_x_uq10p6,
    .point_y_uq10p6,
    .point_command_id,
    .idle
  );
endmodule
