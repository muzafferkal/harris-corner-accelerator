`default_nettype none

// Synthesizable integration top for a bus adapter, the autonomous DMA shell,
// and the streaming Harris implementation.  The external DMA protocol is a
// bus-neutral, one-beat request/response interface; an SoC adapter can map it
// to AXI, TileLink, or another coherent/non-coherent fabric.
module harris_accel_top #(
  parameter int unsigned ADDR_WIDTH = 64
) (
  input  logic                  clk_i,
  input  logic                  rst_ni,

  input  logic                  mmio_valid_i,
  input  logic                  mmio_write_i,
  input  logic [7:0]            mmio_addr_i,
  input  logic [31:0]           mmio_wdata_i,
  input  logic [3:0]            mmio_wstrb_i,
  output logic                  mmio_ready_o,
  output logic [31:0]           mmio_rdata_o,
  output logic                  mmio_error_o,
  output logic                  irq_o,

  output logic                  dma_rd_req_valid_o,
  input  logic                  dma_rd_req_ready_i,
  output logic [ADDR_WIDTH-1:0] dma_rd_req_addr_o,
  input  logic                  dma_rd_rsp_valid_i,
  output logic                  dma_rd_rsp_ready_o,
  input  logic [63:0]           dma_rd_rsp_data_i,
  input  logic [1:0]            dma_rd_rsp_resp_i,

  output logic                  dma_wr_req_valid_o,
  input  logic                  dma_wr_req_ready_i,
  output logic [ADDR_WIDTH-1:0] dma_wr_req_addr_o,
  output logic [63:0]           dma_wr_req_data_o,
  output logic [7:0]            dma_wr_req_strb_o,
  input  logic                  dma_wr_rsp_valid_i,
  output logic                  dma_wr_rsp_ready_o,
  input  logic [1:0]            dma_wr_rsp_resp_i
);
  logic               core_start;
  logic               core_start_ready;
  logic               core_abort;
  logic signed [63:0] core_threshold;
  logic [15:0]        core_command_id;
  logic               core_pixel_valid;
  logic               core_pixel_ready;
  logic [7:0]         core_pixel;
  logic               core_point_valid;
  logic               core_point_ready;
  logic [15:0]        core_point_x;
  logic [15:0]        core_point_y;
  logic               core_busy;
  logic               core_scan_finished;
  logic               core_done;
  logic [15:0]        core_point_command_id;
  logic [31:0]        core_scan_stall_cycles;
  logic [8:0]         core_candidate_occupancy;
  logic               core_rst_n;
  logic               core_abort_drained_q;

  // The core uses synchronous active-low resets.  Holding this signal low
  // from the shell's one-cycle abort pulse through the following active edge
  // discards all pipeline/FIFO state.  The shell does not retire an abort
  // until that same pulse advertises the core as drained.
  assign core_rst_n = rst_ni && !core_abort;

  // DMA requests accepted before ABORT must still receive responses.  Keep
  // the core-side drained acknowledgement asserted while the shell performs
  // that bus drain; a raw one-cycle abort pulse would otherwise disappear
  // before a delayed response returned.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      core_abort_drained_q <= 1'b0;
    end else if (core_start) begin
      core_abort_drained_q <= 1'b0;
    end else if (core_abort) begin
      core_abort_drained_q <= 1'b1;
    end
  end

  harris_accel_dma_shell #(.ADDR_WIDTH(ADDR_WIDTH)) u_dma_shell (
    .clk_i,
    .rst_ni,
    .mmio_valid_i,
    .mmio_write_i,
    .mmio_addr_i,
    .mmio_wdata_i,
    .mmio_wstrb_i,
    .mmio_ready_o,
    .mmio_rdata_o,
    .mmio_error_o,
    .irq_o,
    .core_start_o(core_start),
    .core_abort_o(core_abort),
    .core_threshold_o(core_threshold),
    .core_command_id_o(core_command_id),
    .core_pixel_valid_o(core_pixel_valid),
    .core_pixel_ready_i(core_pixel_ready),
    .core_pixel_o(core_pixel),
    .core_point_valid_i(core_point_valid),
    .core_point_ready_o(core_point_ready),
    .core_point_x_uq10p6_i(core_point_x),
    .core_point_y_uq10p6_i(core_point_y),
    .core_scan_finished_i(core_scan_finished),
    .core_drained_i(core_done || core_abort || core_abort_drained_q),
    .dma_rd_req_valid_o,
    .dma_rd_req_ready_i,
    .dma_rd_req_addr_o,
    .dma_rd_rsp_valid_i,
    .dma_rd_rsp_ready_o,
    .dma_rd_rsp_data_i,
    .dma_rd_rsp_resp_i,
    .dma_wr_req_valid_o,
    .dma_wr_req_ready_i,
    .dma_wr_req_addr_o,
    .dma_wr_req_data_o,
    .dma_wr_req_strb_o,
    .dma_wr_rsp_valid_i,
    .dma_wr_rsp_ready_o,
    .dma_wr_rsp_resp_i
  );

  harris_core u_core (
    .clk(clk_i),
    .rst_n(core_rst_n),
    .start_valid(core_start),
    .start_ready(core_start_ready),
    .start_threshold(core_threshold),
    .start_command_id(core_command_id),
    .pixel_valid(core_pixel_valid),
    .pixel_ready(core_pixel_ready),
    .pixel_data(core_pixel),
    .point_valid(core_point_valid),
    .point_ready(core_point_ready),
    .point_x_uq10p6(core_point_x),
    .point_y_uq10p6(core_point_y),
    .point_command_id(core_point_command_id),
    .busy(core_busy),
    .scan_finished(core_scan_finished),
    .done(core_done),
    .scan_stall_cycles(core_scan_stall_cycles),
    .candidate_occupancy(core_candidate_occupancy)
  );

`ifndef SYNTHESIS
  always_ff @(posedge clk_i) begin
    if (core_rst_n) begin
      if (core_start) begin
        assert (core_start_ready)
          else $error("DMA shell issued START while the core was not ready");
        assert (!core_busy)
          else $error("DMA shell attempted to restart a busy Harris core");
      end
      if (core_done) begin
        assert (!core_point_valid)
          else $error("Harris core marked drained with a point pending");
      end
    end
  end
`endif
endmodule

`default_nettype wire
