module harris_core (
  input  logic               clk,
  input  logic               rst_n,

  input  logic               start_valid,
  output logic               start_ready,
  input  logic signed [63:0] start_threshold,
  input  logic [15:0]        start_command_id,

  input  logic               pixel_valid,
  output logic               pixel_ready,
  input  logic [7:0]         pixel_data,

  output logic               point_valid,
  input  logic               point_ready,
  output logic [15:0]        point_x_uq10p6,
  output logic [15:0]        point_y_uq10p6,
  output logic [15:0]        point_command_id,

  output logic               busy,
  output logic               scan_finished,
  output logic               done,
  output logic [31:0]        scan_stall_cycles,
  output logic [8:0]         candidate_occupancy
);
  logic scan_start_ready;
  logic scan_start_valid;
  logic scan_busy;
  logic scan_done;
  logic [15:0] completed_command_id;
  logic scan_candidate_valid;
  logic scan_candidate_ready;
  logic [255:0] scan_candidate_data;

  logic fifo_out_valid;
  logic fifo_out_ready;
  logic [255:0] fifo_out_data;
  logic fifo_empty;
  logic fifo_full;
  logic fifo_clear;
  logic subpixel_idle;

  assign start_ready = scan_start_ready && fifo_empty && subpixel_idle;
  assign scan_start_valid = start_valid && start_ready;
  assign fifo_clear = scan_start_valid;
  assign scan_finished = scan_done;
  assign done = scan_done && fifo_empty && subpixel_idle;
  assign busy = scan_busy || !fifo_empty || !subpixel_idle;

  harris_scan_core u_scan (
    .clk,
    .rst_n,
    .start_valid(scan_start_valid),
    .start_ready(scan_start_ready),
    .start_threshold,
    .start_command_id,
    .pixel_valid,
    .pixel_ready,
    .pixel_data,
    .candidate_valid(scan_candidate_valid),
    .candidate_ready(scan_candidate_ready),
    .candidate_data(scan_candidate_data),
    .busy(scan_busy),
    .scan_done,
    .completed_command_id,
    .stall_cycles(scan_stall_cycles)
  );

  harris_candidate_fifo #(.WIDTH(256), .DEPTH(256)) u_candidate_fifo (
    .clk,
    .rst_n,
    .clear(fifo_clear),
    .in_valid(scan_candidate_valid),
    .in_ready(scan_candidate_ready),
    .in_data(scan_candidate_data),
    .out_valid(fifo_out_valid),
    .out_ready(fifo_out_ready),
    .out_data(fifo_out_data),
    .empty(fifo_empty),
    .full(fifo_full),
    .occupancy(candidate_occupancy)
  );

  harris_subpixel_core u_subpixel (
    .clk,
    .rst_n,
    .clear(fifo_clear),
    .candidate_valid(fifo_out_valid),
    .candidate_ready(fifo_out_ready),
    .candidate_data(fifo_out_data),
    .point_valid,
    .point_ready,
    .point_x_uq10p6,
    .point_y_uq10p6,
    .point_command_id,
    .idle(subpixel_idle)
  );

`ifndef SYNTHESIS
  always_ff @(posedge clk) begin
    if (rst_n) begin
      if (done) begin
        assert (scan_finished);
        assert (fifo_empty);
        assert (subpixel_idle);
      end
      if (point_valid) begin
        assert (point_command_id == completed_command_id);
      end
    end
  end
`endif
endmodule
