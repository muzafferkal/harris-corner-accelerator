module harris_scan_core (
  input  logic                clk,
  input  logic                rst_n,

  input  logic                start_valid,
  output logic                start_ready,
  input  logic signed [63:0]  start_threshold,
  input  logic [15:0]         start_command_id,

  input  logic                pixel_valid,
  output logic                pixel_ready,
  input  logic [7:0]          pixel_data,

  output logic                candidate_valid,
  input  logic                candidate_ready,
  output logic [255:0]        candidate_data,

  output logic                busy,
  output logic                scan_done,
  output logic [15:0]         completed_command_id,
  output logic [31:0]         stall_cycles
);
  import harris_candidate_pkg::*;

  typedef struct packed {
    logic [25:0] p00;
    logic [24:0] p01;
    logic [24:0] p10;
    logic [23:0] p11;
  } partial25_t;

  function automatic logic signed [10:0] sobel_sum(
      input logic signed [9:0] a,
      input logic signed [9:0] b,
      input logic signed [9:0] c
  );
    logic signed [11:0] wide_a;
    logic signed [11:0] wide_b;
    logic signed [11:0] wide_c;
    logic signed [11:0] total;
    begin
      wide_a = {{2{a[9]}}, a};
      wide_b = {{2{b[9]}}, b};
      wide_c = {{2{c[9]}}, c};
      total = wide_a + (wide_b <<< 1) + wide_c;
      sobel_sum = total[10:0];
    end
  endfunction

  function automatic logic [19:0] square_gradient(
      input logic signed [10:0] value
  );
    logic signed [21:0] product;
    begin
      product = value * value;
      square_gradient = product[19:0];
    end
  endfunction

  function automatic logic signed [20:0] cross_gradient(
      input logic signed [10:0] a,
      input logic signed [10:0] b
  );
    logic signed [21:0] product;
    begin
      product = a * b;
      cross_gradient = product[20:0];
    end
  endfunction

  function automatic logic [21:0] sum3_u20(
      input logic [19:0] a,
      input logic [19:0] b,
      input logic [19:0] c
  );
    sum3_u20 = {2'b0, a} + {2'b0, b} + {2'b0, c};
  endfunction

  function automatic logic signed [22:0] sum3_s21(
      input logic signed [20:0] a,
      input logic signed [20:0] b,
      input logic signed [20:0] c
  );
    sum3_s21 = {{2{a[20]}}, a} + {{2{b[20]}}, b} + {{2{c[20]}}, c};
  endfunction

  function automatic logic [23:0] sum3_u22(
      input logic [21:0] a,
      input logic [21:0] b,
      input logic [21:0] c
  );
    sum3_u22 = {2'b0, a} + {2'b0, b} + {2'b0, c};
  endfunction

  function automatic logic signed [24:0] sum3_s23(
      input logic signed [22:0] a,
      input logic signed [22:0] b,
      input logic signed [22:0] c
  );
    sum3_s23 = {{2{a[22]}}, a} + {{2{b[22]}}, b} + {{2{c[22]}}, c};
  endfunction

  function automatic logic [24:0] abs_s25(
      input logic signed [24:0] value
  );
    logic signed [25:0] extended;
    begin
      extended = {value[24], value};
      abs_s25 = value[24] ? $unsigned(-extended) : $unsigned(extended);
    end
  endfunction

  function automatic partial25_t split_mul25(
      input logic [24:0] a,
      input logic [24:0] b
  );
    partial25_t result;
    begin
      result.p00 = a[12:0] * b[12:0];
      result.p01 = a[12:0] * b[24:13];
      result.p10 = a[24:13] * b[12:0];
      result.p11 = a[24:13] * b[24:13];
      split_mul25 = result;
    end
  endfunction

  function automatic logic [49:0] partial_low(input partial25_t value);
    partial_low = {24'b0, value.p00} + ({25'b0, value.p01} << 13);
  endfunction

  function automatic logic [49:0] partial_high(input partial25_t value);
    partial_high = ({25'b0, value.p10} << 13) +
                   ({26'b0, value.p11} << 26);
  endfunction

  logic active;
  logic accepting_pixels;
  logic global_advance;
  logic signed [63:0] threshold;
  logic [15:0] command_id;
  logic [9:0] input_x;
  logic [8:0] input_y;
  logic pixel_transfer;

  logic [7:0] pixel_rows [0:2][0:639];
  logic [7:0] pixel_taps [0:2][0:1];
  logic [19:0] product_xx_rows [0:2][0:637];
  logic [19:0] product_yy_rows [0:2][0:637];
  logic signed [20:0] product_xy_rows [0:2][0:637];
  logic [19:0] product_xx_taps [0:2][0:1];
  logic [19:0] product_yy_taps [0:2][0:1];
  logic signed [20:0] product_xy_taps [0:2][0:1];
  logic signed [63:0] response_rows [0:4][0:635];
  logic signed [63:0] response_taps [0:4][0:3];

  logic s0_valid;
  logic [7:0] s0_pixel;
  logic [9:0] s0_x;
  logic [8:0] s0_y;

  logic s1_valid;
  logic [7:0] s1_v0, s1_v1, s1_v2;
  logic [9:0] s1_x;
  logic [8:0] s1_y;

  logic s2_valid;
  logic signed [9:0] s2_dx0, s2_dx1, s2_dx2;
  logic signed [9:0] s2_dy0, s2_dy1, s2_dy2;
  logic [9:0] s2_x;
  logic [8:0] s2_y;

  logic s3_valid;
  logic signed [10:0] s3_gx, s3_gy;
  logic [9:0] s3_x;
  logic [8:0] s3_y;

  logic s4_valid;
  logic [19:0] s4_xx, s4_yy;
  logic signed [20:0] s4_xy;
  logic [9:0] s4_x;
  logic [8:0] s4_y;

  logic s5_valid;
  logic [19:0] s5_xx0, s5_xx1, s5_xx2;
  logic [19:0] s5_yy0, s5_yy1, s5_yy2;
  logic signed [20:0] s5_xy0, s5_xy1, s5_xy2;
  logic [9:0] s5_x;
  logic [8:0] s5_y;

  logic s6_valid;
  logic [21:0] s6_xx0, s6_xx1, s6_xx2;
  logic [21:0] s6_yy0, s6_yy1, s6_yy2;
  logic signed [22:0] s6_xy0, s6_xy1, s6_xy2;
  logic [9:0] s6_x;
  logic [8:0] s6_y;

  logic s7_valid;
  logic [23:0] s7_sxx, s7_syy;
  logic signed [24:0] s7_sxy;
  logic [9:0] s7_x;
  logic [8:0] s7_y;

  logic s8_valid;
  logic [24:0] s8_a0, s8_b0, s8_a1, s8_b1, s8_a2, s8_b2;
  logic [9:0] s8_x;
  logic [8:0] s8_y;

  logic s9_valid;
  partial25_t s9_p0, s9_p1, s9_p2;
  logic [9:0] s9_x;
  logic [8:0] s9_y;

  logic s10_valid;
  logic [49:0] s10_lo0, s10_hi0, s10_lo1, s10_hi1, s10_lo2, s10_hi2;
  logic [9:0] s10_x;
  logic [8:0] s10_y;

  logic s11_valid;
  logic [49:0] s11_product0, s11_product1, s11_product2;
  logic [9:0] s11_x;
  logic [8:0] s11_y;

  logic s12_valid;
  logic signed [50:0] s12_det;
  logic [49:0] s12_trace_squared;
  logic [53:0] s12_k9;
  logic [9:0] s12_x;
  logic [8:0] s12_y;

  logic s13_valid;
  logic signed [50:0] s13_det;
  logic [55:0] s13_k41;
  logic [9:0] s13_x;
  logic [8:0] s13_y;

  logic s14_valid;
  logic signed [63:0] s14_response;
  logic [9:0] s14_x;
  logic [8:0] s14_y;

  logic s15_valid;
  logic signed [63:0] s15_r0, s15_r1, s15_r2, s15_r3, s15_r4;
  logic [9:0] s15_x;
  logic [8:0] s15_y;

  logic window_valid;
  logic signed [63:0] response_window [0:24];
  logic [9:0] window_x;
  logic [8:0] window_y;
  logic window_last;
  logic nms_comb_ok;
  integer nms_index;

  logic s17_valid, s17_corner, s17_last;
  logic signed [63:0] s17_center, s17_left, s17_right, s17_up, s17_down;
  logic [9:0] s17_x;
  logic [8:0] s17_y;

  logic signed [64:0] dx_left_signed, dx_right_signed;
  logic signed [64:0] dy_up_signed, dy_down_signed;
  logic [63:0] ax_comb, bx_comb, ay_comb, by_comb;
  logic [64:0] x_den_comb, y_den_comb;
  logic [63:0] x_num_comb, y_num_comb;
  logic x_negative_comb, y_negative_comb;

  logic s18_valid, s18_corner, s18_last;
  logic [9:0] s18_x;
  logic [8:0] s18_y;
  logic [53:0] s18_x_num, s18_x_den, s18_y_num, s18_y_den;
  logic s18_x_negative, s18_y_negative;

  logic s19_valid, s19_corner, s19_last;
  logic [9:0] s19_x;
  logic [8:0] s19_y;
  logic [53:0] s19_x_num, s19_x_den, s19_y_num, s19_y_den;
  logic s19_x_negative, s19_y_negative;

`ifndef SYNTHESIS
  logic candidate_stalled_q;
  logic [255:0] stalled_candidate_data_q;
`endif

  assign busy = active;
  assign start_ready = !active;
  assign candidate_valid = s19_valid && s19_corner;
  assign global_advance = !candidate_valid || candidate_ready;
  assign pixel_ready = active && accepting_pixels && global_advance;
  assign pixel_transfer = pixel_valid && pixel_ready;

  always_comb begin
    candidate_data = '0;
    candidate_data[X_MSB:X_LSB] = s19_x;
    candidate_data[Y_MSB:Y_LSB] = s19_y;
    candidate_data[X_NUM_MSB:X_NUM_LSB] = s19_x_num;
    candidate_data[X_DEN_MSB:X_DEN_LSB] = s19_x_den;
    candidate_data[X_NEG_BIT] = s19_x_negative;
    candidate_data[Y_NUM_MSB:Y_NUM_LSB] = s19_y_num;
    candidate_data[Y_DEN_MSB:Y_DEN_LSB] = s19_y_den;
    candidate_data[Y_NEG_BIT] = s19_y_negative;
    candidate_data[COMMAND_MSB:COMMAND_LSB] = command_id;
  end

  always_comb begin
    nms_comb_ok = window_valid &&
                  ($signed(response_window[12]) > $signed(threshold));
    for (nms_index = 0; nms_index < 25; nms_index = nms_index + 1) begin
      if (nms_index < 12) begin
        if ($signed(response_window[nms_index]) >=
            $signed(response_window[12])) begin
          nms_comb_ok = 1'b0;
        end
      end else if (nms_index > 12) begin
        if ($signed(response_window[nms_index]) >
            $signed(response_window[12])) begin
          nms_comb_ok = 1'b0;
        end
      end
    end
  end

  always_comb begin
    dx_left_signed = {s17_center[63], s17_center} -
                     {s17_left[63], s17_left};
    dx_right_signed = {s17_center[63], s17_center} -
                      {s17_right[63], s17_right};
    dy_up_signed = {s17_center[63], s17_center} -
                   {s17_up[63], s17_up};
    dy_down_signed = {s17_center[63], s17_center} -
                     {s17_down[63], s17_down};
    ax_comb = dx_left_signed[63:0];
    bx_comb = dx_right_signed[63:0];
    ay_comb = dy_up_signed[63:0];
    by_comb = dy_down_signed[63:0];
    x_den_comb = {1'b0, ax_comb} + {1'b0, bx_comb};
    y_den_comb = {1'b0, ay_comb} + {1'b0, by_comb};
    x_negative_comb = ax_comb < bx_comb;
    y_negative_comb = ay_comb < by_comb;
    x_num_comb = x_negative_comb ? bx_comb - ax_comb : ax_comb - bx_comb;
    y_num_comb = y_negative_comb ? by_comb - ay_comb : ay_comb - by_comb;
  end

  always_ff @(posedge clk) begin : pipeline
    integer row;
    logic [1:0] pixel_current;
    logic [1:0] product_current;
    logic [2:0] response_current;
    logic [9:0] product_column;
    logic [9:0] response_column;
    logic [55:0] rounded_k;
    logic signed [63:0] det_extended;
    logic signed [63:0] k_extended;

    if (!rst_n) begin
      active <= 1'b0;
      accepting_pixels <= 1'b0;
      scan_done <= 1'b0;
      completed_command_id <= '0;
      threshold <= '0;
      command_id <= '0;
      input_x <= '0;
      input_y <= '0;
      stall_cycles <= '0;
      s0_valid <= 1'b0;
      s1_valid <= 1'b0;
      s2_valid <= 1'b0;
      s3_valid <= 1'b0;
      s4_valid <= 1'b0;
      s5_valid <= 1'b0;
      s6_valid <= 1'b0;
      s7_valid <= 1'b0;
      s8_valid <= 1'b0;
      s9_valid <= 1'b0;
      s10_valid <= 1'b0;
      s11_valid <= 1'b0;
      s12_valid <= 1'b0;
      s13_valid <= 1'b0;
      s14_valid <= 1'b0;
      s15_valid <= 1'b0;
      window_valid <= 1'b0;
      s17_valid <= 1'b0;
      s18_valid <= 1'b0;
      s19_valid <= 1'b0;
      for (row = 0; row < 3; row = row + 1) begin
        pixel_taps[row][0] <= '0;
        pixel_taps[row][1] <= '0;
        product_xx_taps[row][0] <= '0;
        product_xx_taps[row][1] <= '0;
        product_yy_taps[row][0] <= '0;
        product_yy_taps[row][1] <= '0;
        product_xy_taps[row][0] <= '0;
        product_xy_taps[row][1] <= '0;
      end
      for (row = 0; row < 5; row = row + 1) begin
        response_taps[row][0] <= '0;
        response_taps[row][1] <= '0;
        response_taps[row][2] <= '0;
        response_taps[row][3] <= '0;
      end
    end else if (start_valid && start_ready) begin
      active <= 1'b1;
      accepting_pixels <= 1'b1;
      scan_done <= 1'b0;
      threshold <= start_threshold;
      command_id <= start_command_id;
      completed_command_id <= start_command_id;
      input_x <= '0;
      input_y <= '0;
      stall_cycles <= '0;
      s0_valid <= 1'b0;
      s1_valid <= 1'b0;
      s2_valid <= 1'b0;
      s3_valid <= 1'b0;
      s4_valid <= 1'b0;
      s5_valid <= 1'b0;
      s6_valid <= 1'b0;
      s7_valid <= 1'b0;
      s8_valid <= 1'b0;
      s9_valid <= 1'b0;
      s10_valid <= 1'b0;
      s11_valid <= 1'b0;
      s12_valid <= 1'b0;
      s13_valid <= 1'b0;
      s14_valid <= 1'b0;
      s15_valid <= 1'b0;
      window_valid <= 1'b0;
      s17_valid <= 1'b0;
      s18_valid <= 1'b0;
      s19_valid <= 1'b0;
    end else if (active) begin
      if (!global_advance) begin
        stall_cycles <= stall_cycles + 1'b1;
      end else begin
        if (s19_valid && s19_last) begin
          scan_done <= 1'b1;
          active <= 1'b0;
          completed_command_id <= command_id;
        end

        s19_valid <= s18_valid;
        s19_corner <= s18_corner;
        s19_last <= s18_last;
        s19_x <= s18_x;
        s19_y <= s18_y;
        s19_x_num <= s18_x_num;
        s19_x_den <= s18_x_den;
        s19_x_negative <= s18_x_negative;
        s19_y_num <= s18_y_num;
        s19_y_den <= s18_y_den;
        s19_y_negative <= s18_y_negative;

        s18_valid <= s17_valid;
        s18_corner <= s17_corner;
        s18_last <= s17_last;
        s18_x <= s17_x;
        s18_y <= s17_y;
        s18_x_num <= x_num_comb[53:0];
        s18_x_den <= x_den_comb[53:0];
        s18_x_negative <= x_negative_comb;
        s18_y_num <= y_num_comb[53:0];
        s18_y_den <= y_den_comb[53:0];
        s18_y_negative <= y_negative_comb;

        s17_valid <= window_valid;
        s17_corner <= nms_comb_ok;
        s17_last <= window_last;
        s17_x <= window_x - 2;
        s17_y <= window_y - 2;
        s17_center <= response_window[12];
        s17_left <= response_window[11];
        s17_right <= response_window[13];
        s17_up <= response_window[7];
        s17_down <= response_window[17];

        window_valid <= s15_valid && (s15_x >= 6) && (s15_y >= 6);
        window_x <= s15_x;
        window_y <= s15_y;
        window_last <= (s15_x == 637) && (s15_y == 477);
        if (s15_valid) begin
          response_window[0] <= response_taps[0][0];
          response_window[1] <= response_taps[0][1];
          response_window[2] <= response_taps[0][2];
          response_window[3] <= response_taps[0][3];
          response_window[4] <= s15_r0;
          response_window[5] <= response_taps[1][0];
          response_window[6] <= response_taps[1][1];
          response_window[7] <= response_taps[1][2];
          response_window[8] <= response_taps[1][3];
          response_window[9] <= s15_r1;
          response_window[10] <= response_taps[2][0];
          response_window[11] <= response_taps[2][1];
          response_window[12] <= response_taps[2][2];
          response_window[13] <= response_taps[2][3];
          response_window[14] <= s15_r2;
          response_window[15] <= response_taps[3][0];
          response_window[16] <= response_taps[3][1];
          response_window[17] <= response_taps[3][2];
          response_window[18] <= response_taps[3][3];
          response_window[19] <= s15_r3;
          response_window[20] <= response_taps[4][0];
          response_window[21] <= response_taps[4][1];
          response_window[22] <= response_taps[4][2];
          response_window[23] <= response_taps[4][3];
          response_window[24] <= s15_r4;
          for (row = 0; row < 5; row = row + 1) begin
            if (s15_x == 2) begin
              response_taps[row][0] <= '0;
              response_taps[row][1] <= '0;
              response_taps[row][2] <= '0;
              case (row)
                0: response_taps[row][3] <= s15_r0;
                1: response_taps[row][3] <= s15_r1;
                2: response_taps[row][3] <= s15_r2;
                3: response_taps[row][3] <= s15_r3;
                default: response_taps[row][3] <= s15_r4;
              endcase
            end else begin
              response_taps[row][0] <= response_taps[row][1];
              response_taps[row][1] <= response_taps[row][2];
              response_taps[row][2] <= response_taps[row][3];
              case (row)
                0: response_taps[row][3] <= s15_r0;
                1: response_taps[row][3] <= s15_r1;
                2: response_taps[row][3] <= s15_r2;
                3: response_taps[row][3] <= s15_r3;
                default: response_taps[row][3] <= s15_r4;
              endcase
            end
          end
        end

        s15_valid <= s14_valid;
        s15_x <= s14_x;
        s15_y <= s14_y;
        if (s14_valid) begin
          response_current = s14_y % 5;
          response_column = s14_x - 2;
          s15_r0 <= response_rows[(s14_y + 1) % 5][response_column];
          s15_r1 <= response_rows[(s14_y + 2) % 5][response_column];
          s15_r2 <= response_rows[(s14_y + 3) % 5][response_column];
          s15_r3 <= response_rows[(s14_y + 4) % 5][response_column];
          s15_r4 <= s14_response;
          response_rows[response_current][response_column] <= s14_response;
        end

        s14_valid <= s13_valid;
        s14_x <= s13_x;
        s14_y <= s13_y;
        rounded_k = s13_k41 + 56'd512;
        det_extended = {{13{s13_det[50]}}, s13_det};
        k_extended = $signed({8'b0, rounded_k[55:10]});
        s14_response <= det_extended - k_extended;

        s13_valid <= s12_valid;
        s13_x <= s12_x;
        s13_y <= s12_y;
        s13_det <= s12_det;
        s13_k41 <= {2'b0, s12_k9} + ({6'b0, s12_trace_squared} << 5);

        s12_valid <= s11_valid;
        s12_x <= s11_x;
        s12_y <= s11_y;
        s12_det <= $signed({1'b0, s11_product0}) -
                   $signed({1'b0, s11_product1});
        s12_trace_squared <= s11_product2;
        s12_k9 <= {4'b0, s11_product2} + ({4'b0, s11_product2} << 3);

        s11_valid <= s10_valid;
        s11_x <= s10_x;
        s11_y <= s10_y;
        s11_product0 <= s10_lo0 + s10_hi0;
        s11_product1 <= s10_lo1 + s10_hi1;
        s11_product2 <= s10_lo2 + s10_hi2;

        s10_valid <= s9_valid;
        s10_x <= s9_x;
        s10_y <= s9_y;
        s10_lo0 <= partial_low(s9_p0);
        s10_hi0 <= partial_high(s9_p0);
        s10_lo1 <= partial_low(s9_p1);
        s10_hi1 <= partial_high(s9_p1);
        s10_lo2 <= partial_low(s9_p2);
        s10_hi2 <= partial_high(s9_p2);

        s9_valid <= s8_valid;
        s9_x <= s8_x;
        s9_y <= s8_y;
        s9_p0 <= split_mul25(s8_a0, s8_b0);
        s9_p1 <= split_mul25(s8_a1, s8_b1);
        s9_p2 <= split_mul25(s8_a2, s8_b2);

        s8_valid <= s7_valid;
        s8_x <= s7_x;
        s8_y <= s7_y;
        s8_a0 <= {1'b0, s7_sxx};
        s8_b0 <= {1'b0, s7_syy};
        s8_a1 <= abs_s25(s7_sxy);
        s8_b1 <= abs_s25(s7_sxy);
        s8_a2 <= {1'b0, s7_sxx} + {1'b0, s7_syy};
        s8_b2 <= {1'b0, s7_sxx} + {1'b0, s7_syy};

        s7_valid <= s6_valid;
        s7_x <= s6_x - 1;
        s7_y <= s6_y - 1;
        s7_sxx <= sum3_u22(s6_xx0, s6_xx1, s6_xx2);
        s7_syy <= sum3_u22(s6_yy0, s6_yy1, s6_yy2);
        s7_sxy <= sum3_s23(s6_xy0, s6_xy1, s6_xy2);

        s6_valid <= s5_valid && (s5_x >= 3) && (s5_y >= 3);
        s6_x <= s5_x;
        s6_y <= s5_y;
        if (s5_valid) begin
          s6_xx0 <= sum3_u20(product_xx_taps[0][0], product_xx_taps[0][1], s5_xx0);
          s6_xx1 <= sum3_u20(product_xx_taps[1][0], product_xx_taps[1][1], s5_xx1);
          s6_xx2 <= sum3_u20(product_xx_taps[2][0], product_xx_taps[2][1], s5_xx2);
          s6_yy0 <= sum3_u20(product_yy_taps[0][0], product_yy_taps[0][1], s5_yy0);
          s6_yy1 <= sum3_u20(product_yy_taps[1][0], product_yy_taps[1][1], s5_yy1);
          s6_yy2 <= sum3_u20(product_yy_taps[2][0], product_yy_taps[2][1], s5_yy2);
          s6_xy0 <= sum3_s21(product_xy_taps[0][0], product_xy_taps[0][1], s5_xy0);
          s6_xy1 <= sum3_s21(product_xy_taps[1][0], product_xy_taps[1][1], s5_xy1);
          s6_xy2 <= sum3_s21(product_xy_taps[2][0], product_xy_taps[2][1], s5_xy2);
          for (row = 0; row < 3; row = row + 1) begin
            if (s5_x == 1) begin
              product_xx_taps[row][0] <= '0;
              product_yy_taps[row][0] <= '0;
              product_xy_taps[row][0] <= '0;
            end else begin
              product_xx_taps[row][0] <= product_xx_taps[row][1];
              product_yy_taps[row][0] <= product_yy_taps[row][1];
              product_xy_taps[row][0] <= product_xy_taps[row][1];
            end
          end
          product_xx_taps[0][1] <= s5_xx0;
          product_xx_taps[1][1] <= s5_xx1;
          product_xx_taps[2][1] <= s5_xx2;
          product_yy_taps[0][1] <= s5_yy0;
          product_yy_taps[1][1] <= s5_yy1;
          product_yy_taps[2][1] <= s5_yy2;
          product_xy_taps[0][1] <= s5_xy0;
          product_xy_taps[1][1] <= s5_xy1;
          product_xy_taps[2][1] <= s5_xy2;
        end

        s5_valid <= s4_valid;
        s5_x <= s4_x;
        s5_y <= s4_y;
        if (s4_valid) begin
          product_current = s4_y % 3;
          product_column = s4_x - 1;
          s5_xx0 <= product_xx_rows[(s4_y + 1) % 3][product_column];
          s5_xx1 <= product_xx_rows[(s4_y + 2) % 3][product_column];
          s5_xx2 <= s4_xx;
          s5_yy0 <= product_yy_rows[(s4_y + 1) % 3][product_column];
          s5_yy1 <= product_yy_rows[(s4_y + 2) % 3][product_column];
          s5_yy2 <= s4_yy;
          s5_xy0 <= product_xy_rows[(s4_y + 1) % 3][product_column];
          s5_xy1 <= product_xy_rows[(s4_y + 2) % 3][product_column];
          s5_xy2 <= s4_xy;
          product_xx_rows[product_current][product_column] <= s4_xx;
          product_yy_rows[product_current][product_column] <= s4_yy;
          product_xy_rows[product_current][product_column] <= s4_xy;
        end

        s4_valid <= s3_valid;
        s4_x <= s3_x;
        s4_y <= s3_y;
        s4_xx <= square_gradient(s3_gx);
        s4_yy <= square_gradient(s3_gy);
        s4_xy <= cross_gradient(s3_gx, s3_gy);

        s3_valid <= s2_valid;
        s3_x <= s2_x;
        s3_y <= s2_y;
        s3_gx <= sobel_sum(s2_dx0, s2_dx1, s2_dx2);
        s3_gy <= sobel_sum(s2_dy0, s2_dy1, s2_dy2);

        s2_valid <= s1_valid && (s1_x >= 2) && (s1_y >= 2);
        s2_x <= s1_x - 1;
        s2_y <= s1_y - 1;
        if (s1_valid) begin
          s2_dx0 <= $signed({2'b0, s1_v0}) - $signed({2'b0, pixel_taps[0][0]});
          s2_dx1 <= $signed({2'b0, s1_v1}) - $signed({2'b0, pixel_taps[1][0]});
          s2_dx2 <= $signed({2'b0, s1_v2}) - $signed({2'b0, pixel_taps[2][0]});
          s2_dy0 <= $signed({2'b0, pixel_taps[2][0]}) - $signed({2'b0, pixel_taps[0][0]});
          s2_dy1 <= $signed({2'b0, pixel_taps[2][1]}) - $signed({2'b0, pixel_taps[0][1]});
          s2_dy2 <= $signed({2'b0, s1_v2}) - $signed({2'b0, s1_v0});
          for (row = 0; row < 3; row = row + 1) begin
            if (s1_x == 0) begin
              pixel_taps[row][0] <= '0;
            end else begin
              pixel_taps[row][0] <= pixel_taps[row][1];
            end
          end
          pixel_taps[0][1] <= s1_v0;
          pixel_taps[1][1] <= s1_v1;
          pixel_taps[2][1] <= s1_v2;
        end

        s1_valid <= s0_valid;
        s1_x <= s0_x;
        s1_y <= s0_y;
        if (s0_valid) begin
          pixel_current = s0_y % 3;
          s1_v0 <= pixel_rows[(s0_y + 1) % 3][s0_x];
          s1_v1 <= pixel_rows[(s0_y + 2) % 3][s0_x];
          s1_v2 <= s0_pixel;
          pixel_rows[pixel_current][s0_x] <= s0_pixel;
        end

        s0_valid <= pixel_transfer;
        if (pixel_transfer) begin
          s0_pixel <= pixel_data;
          s0_x <= input_x;
          s0_y <= input_y;
          if (input_x == 639) begin
            input_x <= 0;
            if (input_y == 479) begin
              accepting_pixels <= 1'b0;
            end else begin
              input_y <= input_y + 1'b1;
            end
          end else begin
            input_x <= input_x + 1'b1;
          end
        end
      end
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      candidate_stalled_q <= 1'b0;
      stalled_candidate_data_q <= '0;
    end else begin
      // Compare against explicit prior-cycle state. Procedural $stable has
      // tool-dependent sampling semantics on the first stalled cycle.
      if (candidate_stalled_q) begin
        assert (candidate_valid);
        assert (candidate_data == stalled_candidate_data_q);
      end
      candidate_stalled_q <= candidate_valid && !candidate_ready;
      if (candidate_valid && !candidate_ready) begin
        stalled_candidate_data_q <= candidate_data;
      end
      if (s17_valid && s17_corner) begin
        assert (dx_left_signed > 0);
        assert (dx_right_signed >= 0);
        assert (dy_up_signed > 0);
        assert (dy_down_signed >= 0);
        assert (x_num_comb <= x_den_comb);
        assert (y_num_comb <= y_den_comb);
        assert (x_num_comb[63:54] == 0);
        assert (y_num_comb[63:54] == 0);
        assert (x_den_comb[64:54] == 0);
        assert (y_den_comb[64:54] == 0);
      end
      if (scan_done) begin
        assert (!active);
      end
    end
  end
`endif
endmodule
