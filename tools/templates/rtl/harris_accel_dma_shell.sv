`default_nettype none

module harris_accel_dma_shell #(
  parameter int unsigned ADDR_WIDTH = 64
) (
  input  logic                  clk_i,
  input  logic                  rst_ni,

  // Bus-neutral 32-bit MMIO target.  One request completes in one cycle.
  input  logic                  mmio_valid_i,
  input  logic                  mmio_write_i,
  input  logic [7:0]            mmio_addr_i,
  input  logic [31:0]           mmio_wdata_i,
  input  logic [3:0]            mmio_wstrb_i,
  output logic                  mmio_ready_o,
  output logic [31:0]           mmio_rdata_o,
  output logic                  mmio_error_o,
  output logic                  irq_o,

  // Streaming Harris core contract.
  output logic                  core_start_o,
  output logic                  core_abort_o,
  output logic signed [63:0]    core_threshold_o,
  output logic [15:0]           core_command_id_o,
  output logic                  core_pixel_valid_o,
  input  logic                  core_pixel_ready_i,
  output logic [7:0]            core_pixel_o,
  input  logic                  core_point_valid_i,
  output logic                  core_point_ready_o,
  input  logic [15:0]           core_point_x_uq10p6_i,
  input  logic [15:0]           core_point_y_uq10p6_i,
  input  logic                  core_scan_finished_i,
  input  logic                  core_drained_i,

  // Bus-neutral single-beat, 64-bit DMA read channel.
  output logic                  dma_rd_req_valid_o,
  input  logic                  dma_rd_req_ready_i,
  output logic [ADDR_WIDTH-1:0] dma_rd_req_addr_o,
  input  logic                  dma_rd_rsp_valid_i,
  output logic                  dma_rd_rsp_ready_o,
  input  logic [63:0]           dma_rd_rsp_data_i,
  input  logic [1:0]            dma_rd_rsp_resp_i,

  // Bus-neutral single-beat, 64-bit DMA write channel.
  output logic                  dma_wr_req_valid_o,
  input  logic                  dma_wr_req_ready_i,
  output logic [ADDR_WIDTH-1:0] dma_wr_req_addr_o,
  output logic [63:0]           dma_wr_req_data_o,
  output logic [7:0]            dma_wr_req_strb_o,
  input  logic                  dma_wr_rsp_valid_i,
  output logic                  dma_wr_rsp_ready_o,
  input  logic [1:0]            dma_wr_rsp_resp_i
);

  localparam logic [31:0] ID_VALUE       = 32'h4841_5252;
  localparam logic [31:0] VERSION_VALUE  = 32'h0001_0000;
  localparam logic [31:0] CAPABILITIES   = 32'h0000_007f;
  localparam logic [31:0] VGA_BYTES      = 32'd307200;
  localparam logic [31:0] MAX_CORNERS    = 32'd33338;
  localparam logic [31:0] GEOMETRY_VALUE = 32'h01e0_0280;
  localparam logic [31:0] BLOCK_BYTES_VALUE = 32'h0000_005c;

  localparam logic [7:0] REG_ID                = 8'h00;
  localparam logic [7:0] REG_VERSION           = 8'h04;
  localparam logic [7:0] REG_CAPABILITIES      = 8'h08;
  localparam logic [7:0] REG_CONTROL           = 8'h0c;
  localparam logic [7:0] REG_STATUS            = 8'h10;
  localparam logic [7:0] REG_IRQ_ENABLE        = 8'h14;
  localparam logic [7:0] REG_IRQ_STATUS        = 8'h18;
  localparam logic [7:0] REG_COMMAND_ID        = 8'h1c;
  localparam logic [7:0] REG_INPUT_ADDR_LO     = 8'h20;
  localparam logic [7:0] REG_INPUT_ADDR_HI     = 8'h24;
  localparam logic [7:0] REG_OUTPUT_ADDR_LO    = 8'h28;
  localparam logic [7:0] REG_OUTPUT_ADDR_HI    = 8'h2c;
  localparam logic [7:0] REG_OUTPUT_CAPACITY   = 8'h30;
  localparam logic [7:0] REG_THRESHOLD_LO      = 8'h34;
  localparam logic [7:0] REG_THRESHOLD_HI      = 8'h38;
  localparam logic [7:0] REG_IMAGE_GEOMETRY    = 8'h3c;
  localparam logic [7:0] REG_LAST_ERROR        = 8'h40;
  localparam logic [7:0] REG_POINTS_WRITTEN    = 8'h44;
  localparam logic [7:0] REG_BYTES_READ        = 8'h48;
  localparam logic [7:0] REG_BYTES_WRITTEN     = 8'h4c;
  localparam logic [7:0] REG_COMPLETED_COMMAND = 8'h50;
  localparam logic [7:0] REG_SCRATCH           = 8'h54;
  localparam logic [7:0] REG_BLOCK_BYTES       = 8'h58;

  localparam logic [31:0] CTRL_START       = 32'h0000_0001;
  localparam logic [31:0] CTRL_ABORT       = 32'h0000_0002;
  localparam logic [31:0] CTRL_CLEAR_FLAGS = 32'h0000_0004;

  localparam logic [31:0] IRQ_DONE    = 32'h0000_0001;
  localparam logic [31:0] IRQ_ERROR   = 32'h0000_0002;
  localparam logic [31:0] IRQ_ABORTED = 32'h0000_0004;
  localparam logic [31:0] IRQ_MASK    = IRQ_DONE | IRQ_ERROR | IRQ_ABORTED;

  localparam logic [31:0] ERR_NONE             = 32'd0;
  localparam logic [31:0] ERR_BAD_ALIGNMENT    = 32'd1;
  localparam logic [31:0] ERR_BAD_CAPACITY     = 32'd2;
  localparam logic [31:0] ERR_BAD_GEOMETRY     = 32'd3;
  localparam logic [31:0] ERR_ADDRESS_OVERFLOW = 32'd4;
  localparam logic [31:0] ERR_BUFFER_OVERLAP   = 32'd5;
  localparam logic [31:0] ERR_DMA_READ         = 32'd6;
  localparam logic [31:0] ERR_DMA_WRITE        = 32'd7;
  localparam logic [31:0] ERR_OUTPUT_OVERFLOW  = 32'd8;

  typedef enum logic [2:0] {
    CMD_IDLE,
    CMD_RUN,
    CMD_DRAIN_ABORT,
    CMD_DRAIN_ERROR,
    CMD_COMMIT
  } command_state_t;

  typedef enum logic [1:0] {
    WR_POINT_SINGLE,
    WR_POINT_SPLIT_FIRST,
    WR_POINT_SPLIT_SECOND,
    WR_COUNT
  } write_kind_t;

  command_state_t command_state_q;
  write_kind_t write_kind_q;

  logic [63:0] cfg_input_addr_q;
  logic [63:0] cfg_output_addr_q;
  logic [31:0] cfg_capacity_q;
  logic [63:0] cfg_threshold_q;
  logic [31:0] cfg_geometry_q;
  logic [15:0] cfg_command_id_q;
  logic [31:0] scratch_q;

  logic [31:0] irq_enable_q;
  logic [31:0] irq_status_q;
  logic done_q;
  logic error_q;
  logic aborted_q;
  logic [31:0] last_error_q;
  logic [15:0] completed_command_q;
  logic [31:0] points_written_q;
  logic [31:0] bytes_read_q;
  logic [31:0] bytes_written_q;

  logic [31:0] rd_next_offset_q;
  logic rd_req_pending_q;
  logic rd_rsp_outstanding_q;
  logic [63:0] rd_req_addr_q;
  logic rd_word_valid_q;
  logic [63:0] rd_word_q;
  logic [2:0] rd_lane_q;

  logic wr_req_pending_q;
  logic wr_rsp_outstanding_q;
  logic [63:0] wr_req_addr_q;
  logic [63:0] wr_req_data_q;
  logic [7:0] wr_req_strb_q;
  logic point_active_q;
  logic [15:0] point_y_q;

  logic [64:0] input_end_ext;
  logic [64:0] output_end_ext;
  logic [64:0] output_size_ext;
  logic [31:0] validation_error;

  logic mmio_fire;
  logic control_write;
  logic start_event;
  logic abort_event;
  logic clear_event;
  logic rd_req_fire;
  logic rd_rsp_fire;
  logic wr_req_fire;
  logic wr_rsp_fire;
  logic pixel_fire;
  logic point_fire;
  logic output_overflow_event;
  logic dma_read_error_event;
  logic dma_write_error_event;
  logic terminal_event;
  logic command_dma_quiet;

  function automatic logic [31:0] merge_wstrb32(
      input logic [31:0] old_value,
      input logic [31:0] new_value,
      input logic [3:0] byte_enable);
    logic [31:0] value;
    value = old_value;
    for (int unsigned byte_index = 0; byte_index < 4; byte_index++) begin
      if (byte_enable[byte_index]) begin
        value[byte_index*8 +: 8] = new_value[byte_index*8 +: 8];
      end
    end
    return value;
  endfunction

  function automatic logic valid_register(input logic [7:0] address);
    case (address)
      REG_ID, REG_VERSION, REG_CAPABILITIES, REG_CONTROL, REG_STATUS,
      REG_IRQ_ENABLE, REG_IRQ_STATUS, REG_COMMAND_ID, REG_INPUT_ADDR_LO,
      REG_INPUT_ADDR_HI, REG_OUTPUT_ADDR_LO, REG_OUTPUT_ADDR_HI,
      REG_OUTPUT_CAPACITY, REG_THRESHOLD_LO, REG_THRESHOLD_HI,
      REG_IMAGE_GEOMETRY, REG_LAST_ERROR, REG_POINTS_WRITTEN,
      REG_BYTES_READ, REG_BYTES_WRITTEN, REG_COMPLETED_COMMAND,
      REG_SCRATCH, REG_BLOCK_BYTES: valid_register = 1'b1;
      default: valid_register = 1'b0;
    endcase
  endfunction

  function automatic logic writable_register(input logic [7:0] address);
    case (address)
      REG_CONTROL, REG_IRQ_ENABLE, REG_IRQ_STATUS, REG_COMMAND_ID,
      REG_INPUT_ADDR_LO, REG_INPUT_ADDR_HI, REG_OUTPUT_ADDR_LO,
      REG_OUTPUT_ADDR_HI, REG_OUTPUT_CAPACITY, REG_THRESHOLD_LO,
      REG_THRESHOLD_HI, REG_IMAGE_GEOMETRY, REG_SCRATCH:
        writable_register = 1'b1;
      default: writable_register = 1'b0;
    endcase
  endfunction

  function automatic logic configuration_register(input logic [7:0] address);
    case (address)
      REG_COMMAND_ID, REG_INPUT_ADDR_LO, REG_INPUT_ADDR_HI,
      REG_OUTPUT_ADDR_LO, REG_OUTPUT_ADDR_HI, REG_OUTPUT_CAPACITY,
      REG_THRESHOLD_LO, REG_THRESHOLD_HI, REG_IMAGE_GEOMETRY:
        configuration_register = 1'b1;
      default: configuration_register = 1'b0;
    endcase
  endfunction

  function automatic logic [3:0] byte_count8(input logic [7:0] strobe);
    logic [3:0] count;
    count = 4'd0;
    for (int unsigned bit_index = 0; bit_index < 8; bit_index++) begin
      count = count + strobe[bit_index];
    end
    return count;
  endfunction

  initial begin
    assert (ADDR_WIDTH == 64)
      else $error("harris_accel_dma_shell requires ADDR_WIDTH=64");
  end

  always_comb begin
    output_size_ext = 65'd2 + ({33'd0, cfg_capacity_q} << 2);
    input_end_ext = {1'b0, cfg_input_addr_q} + 65'd307200;
    output_end_ext = {1'b0, cfg_output_addr_q} + output_size_ext;

    validation_error = ERR_NONE;
    if ((cfg_input_addr_q[2:0] != 3'b000) ||
        (cfg_output_addr_q[2:0] != 3'b000)) begin
      validation_error = ERR_BAD_ALIGNMENT;
    end else if ((cfg_capacity_q == 0) || (cfg_capacity_q > MAX_CORNERS)) begin
      validation_error = ERR_BAD_CAPACITY;
    end else if (cfg_geometry_q != GEOMETRY_VALUE) begin
      validation_error = ERR_BAD_GEOMETRY;
    end else if (input_end_ext[64] || output_end_ext[64]) begin
      validation_error = ERR_ADDRESS_OVERFLOW;
    end else if (({1'b0, cfg_input_addr_q} < output_end_ext) &&
                 ({1'b0, cfg_output_addr_q} < input_end_ext)) begin
      validation_error = ERR_BUFFER_OVERLAP;
    end
  end

  always_comb begin
    mmio_ready_o = 1'b1;
    mmio_rdata_o = 32'd0;
    case (mmio_addr_i)
      REG_ID:                mmio_rdata_o = ID_VALUE;
      REG_VERSION:           mmio_rdata_o = VERSION_VALUE;
      REG_CAPABILITIES:      mmio_rdata_o = CAPABILITIES;
      REG_CONTROL:           mmio_rdata_o = 32'd0;
      REG_STATUS: begin
        mmio_rdata_o[0] = command_state_q != CMD_IDLE;
        mmio_rdata_o[1] = done_q;
        mmio_rdata_o[2] = error_q;
        mmio_rdata_o[3] = aborted_q;
        mmio_rdata_o[4] = |irq_status_q;
        mmio_rdata_o[5] = command_state_q == CMD_IDLE;
        mmio_rdata_o[6] = core_scan_finished_i;
      end
      REG_IRQ_ENABLE:        mmio_rdata_o = irq_enable_q;
      REG_IRQ_STATUS:        mmio_rdata_o = irq_status_q;
      REG_COMMAND_ID:        mmio_rdata_o = {16'd0, cfg_command_id_q};
      REG_INPUT_ADDR_LO:     mmio_rdata_o = cfg_input_addr_q[31:0];
      REG_INPUT_ADDR_HI:     mmio_rdata_o = cfg_input_addr_q[63:32];
      REG_OUTPUT_ADDR_LO:    mmio_rdata_o = cfg_output_addr_q[31:0];
      REG_OUTPUT_ADDR_HI:    mmio_rdata_o = cfg_output_addr_q[63:32];
      REG_OUTPUT_CAPACITY:   mmio_rdata_o = cfg_capacity_q;
      REG_THRESHOLD_LO:      mmio_rdata_o = cfg_threshold_q[31:0];
      REG_THRESHOLD_HI:      mmio_rdata_o = cfg_threshold_q[63:32];
      REG_IMAGE_GEOMETRY:    mmio_rdata_o = cfg_geometry_q;
      REG_LAST_ERROR:        mmio_rdata_o = last_error_q;
      REG_POINTS_WRITTEN:    mmio_rdata_o = points_written_q;
      REG_BYTES_READ:        mmio_rdata_o = bytes_read_q;
      REG_BYTES_WRITTEN:     mmio_rdata_o = bytes_written_q;
      REG_COMPLETED_COMMAND: mmio_rdata_o = {16'd0, completed_command_q};
      REG_SCRATCH:           mmio_rdata_o = scratch_q;
      REG_BLOCK_BYTES:       mmio_rdata_o = BLOCK_BYTES_VALUE;
      default:               mmio_rdata_o = 32'd0;
    endcase

    mmio_error_o = mmio_valid_i &&
                   ((mmio_addr_i[1:0] != 2'b00) ||
                    !valid_register(mmio_addr_i) ||
                    (mmio_write_i && !writable_register(mmio_addr_i)) ||
                    (mmio_write_i && configuration_register(mmio_addr_i) &&
                     (command_state_q != CMD_IDLE)) ||
                    (mmio_write_i && (mmio_addr_i == REG_COMMAND_ID) &&
                     (((mmio_wstrb_i[3] && (mmio_wdata_i[31:24] != 0)) ||
                       (mmio_wstrb_i[2] && (mmio_wdata_i[23:16] != 0))))) ||
                    (mmio_write_i && (mmio_addr_i == REG_CONTROL) &&
                     mmio_wstrb_i[0] && mmio_wdata_i[0] &&
                     (command_state_q != CMD_IDLE)));
  end

  assign mmio_fire = mmio_valid_i && mmio_ready_o && !mmio_error_o;
  assign control_write = mmio_fire && mmio_write_i &&
                         (mmio_addr_i == REG_CONTROL) && mmio_wstrb_i[0];
  assign start_event = control_write && ((mmio_wdata_i & CTRL_START) != 0);
  assign abort_event = control_write && ((mmio_wdata_i & CTRL_ABORT) != 0) &&
                       ((command_state_q == CMD_RUN) ||
                        ((command_state_q == CMD_COMMIT) &&
                         wr_req_pending_q && !wr_rsp_outstanding_q));
  assign clear_event = control_write &&
                       ((mmio_wdata_i & CTRL_CLEAR_FLAGS) != 0) &&
                       (command_state_q == CMD_IDLE);

  assign core_threshold_o = $signed(cfg_threshold_q);
  assign core_command_id_o = cfg_command_id_q;
  assign core_pixel_valid_o = (command_state_q == CMD_RUN) && rd_word_valid_q;
  assign core_pixel_o = rd_word_q[rd_lane_q*8 +: 8];
  assign core_point_ready_o = (command_state_q == CMD_RUN) &&
                              !point_active_q && !wr_req_pending_q &&
                              !wr_rsp_outstanding_q &&
                              (points_written_q < cfg_capacity_q);

  assign dma_rd_req_valid_o = rd_req_pending_q;
  assign dma_rd_req_addr_o = rd_req_addr_q[ADDR_WIDTH-1:0];
  assign dma_rd_rsp_ready_o = rd_rsp_outstanding_q;
  assign dma_wr_req_valid_o = wr_req_pending_q;
  assign dma_wr_req_addr_o = wr_req_addr_q[ADDR_WIDTH-1:0];
  assign dma_wr_req_data_o = wr_req_data_q;
  assign dma_wr_req_strb_o = wr_req_strb_q;
  assign dma_wr_rsp_ready_o = wr_rsp_outstanding_q;

  assign rd_req_fire = dma_rd_req_valid_o && dma_rd_req_ready_i;
  assign rd_rsp_fire = dma_rd_rsp_valid_i && dma_rd_rsp_ready_o;
  assign wr_req_fire = dma_wr_req_valid_o && dma_wr_req_ready_i;
  assign wr_rsp_fire = dma_wr_rsp_valid_i && dma_wr_rsp_ready_o;
  assign pixel_fire = core_pixel_valid_o && core_pixel_ready_i;
  assign point_fire = core_point_valid_i && core_point_ready_o;
  assign output_overflow_event = (command_state_q == CMD_RUN) &&
                                 core_point_valid_i &&
                                 (points_written_q >= cfg_capacity_q);
  assign dma_read_error_event = rd_rsp_fire && (dma_rd_rsp_resp_i != 2'b00);
  assign dma_write_error_event = wr_rsp_fire && (dma_wr_rsp_resp_i != 2'b00);
  // A terminal event may coincide with an otherwise legal producer event.
  // Interlock every request-creation site so that only requests which were
  // already visible before this edge are allowed to drain afterward.
  assign terminal_event = abort_event || dma_read_error_event ||
                          dma_write_error_event || output_overflow_event;
  assign command_dma_quiet = !rd_req_pending_q && !rd_rsp_outstanding_q &&
                             !wr_req_pending_q && !wr_rsp_outstanding_q &&
                             !point_active_q;
  assign irq_o = |(irq_enable_q & irq_status_q);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      command_state_q <= CMD_IDLE;
      write_kind_q <= WR_POINT_SINGLE;
      cfg_input_addr_q <= 64'd0;
      cfg_output_addr_q <= 64'd0;
      cfg_capacity_q <= MAX_CORNERS;
      cfg_threshold_q <= 64'd8000000000;
      cfg_geometry_q <= GEOMETRY_VALUE;
      cfg_command_id_q <= 16'd0;
      scratch_q <= 32'd0;
      irq_enable_q <= 32'd0;
      irq_status_q <= 32'd0;
      done_q <= 1'b0;
      error_q <= 1'b0;
      aborted_q <= 1'b0;
      last_error_q <= ERR_NONE;
      completed_command_q <= 16'd0;
      points_written_q <= 32'd0;
      bytes_read_q <= 32'd0;
      bytes_written_q <= 32'd0;
      rd_next_offset_q <= 32'd0;
      rd_req_pending_q <= 1'b0;
      rd_rsp_outstanding_q <= 1'b0;
      rd_req_addr_q <= 64'd0;
      rd_word_valid_q <= 1'b0;
      rd_word_q <= 64'd0;
      rd_lane_q <= 3'd0;
      wr_req_pending_q <= 1'b0;
      wr_rsp_outstanding_q <= 1'b0;
      wr_req_addr_q <= 64'd0;
      wr_req_data_q <= 64'd0;
      wr_req_strb_q <= 8'd0;
      point_active_q <= 1'b0;
      point_y_q <= 16'd0;
      core_start_o <= 1'b0;
      core_abort_o <= 1'b0;
    end else begin
      core_start_o <= 1'b0;
      core_abort_o <= 1'b0;

      // W1C interrupt acknowledgement is legal while a command is active.
      if (mmio_fire && mmio_write_i && (mmio_addr_i == REG_IRQ_STATUS)) begin
        irq_status_q <= irq_status_q & ~(mmio_wdata_i &
                         {{8{mmio_wstrb_i[3]}}, {8{mmio_wstrb_i[2]}},
                          {8{mmio_wstrb_i[1]}}, {8{mmio_wstrb_i[0]}}} &
                         IRQ_MASK);
      end
      if (mmio_fire && mmio_write_i && (mmio_addr_i == REG_IRQ_ENABLE)) begin
        irq_enable_q <= merge_wstrb32(irq_enable_q, mmio_wdata_i,
                                      mmio_wstrb_i) & IRQ_MASK;
      end
      if (mmio_fire && mmio_write_i && (mmio_addr_i == REG_SCRATCH)) begin
        scratch_q <= merge_wstrb32(scratch_q, mmio_wdata_i, mmio_wstrb_i);
      end

      // Configuration is immutable while BUSY.
      if (mmio_fire && mmio_write_i && (command_state_q == CMD_IDLE)) begin
        case (mmio_addr_i)
          REG_COMMAND_ID: begin
            if (mmio_wstrb_i[0]) begin
              cfg_command_id_q[7:0] <= mmio_wdata_i[7:0];
            end
            if (mmio_wstrb_i[1]) begin
              cfg_command_id_q[15:8] <= mmio_wdata_i[15:8];
            end
          end
          REG_INPUT_ADDR_LO:
            cfg_input_addr_q[31:0] <= merge_wstrb32(cfg_input_addr_q[31:0],
                                                    mmio_wdata_i, mmio_wstrb_i);
          REG_INPUT_ADDR_HI:
            cfg_input_addr_q[63:32] <= merge_wstrb32(cfg_input_addr_q[63:32],
                                                     mmio_wdata_i, mmio_wstrb_i);
          REG_OUTPUT_ADDR_LO:
            cfg_output_addr_q[31:0] <= merge_wstrb32(cfg_output_addr_q[31:0],
                                                     mmio_wdata_i, mmio_wstrb_i);
          REG_OUTPUT_ADDR_HI:
            cfg_output_addr_q[63:32] <= merge_wstrb32(cfg_output_addr_q[63:32],
                                                      mmio_wdata_i, mmio_wstrb_i);
          REG_OUTPUT_CAPACITY:
            cfg_capacity_q <= merge_wstrb32(cfg_capacity_q, mmio_wdata_i,
                                            mmio_wstrb_i);
          REG_THRESHOLD_LO:
            cfg_threshold_q[31:0] <= merge_wstrb32(cfg_threshold_q[31:0],
                                                   mmio_wdata_i, mmio_wstrb_i);
          REG_THRESHOLD_HI:
            cfg_threshold_q[63:32] <= merge_wstrb32(cfg_threshold_q[63:32],
                                                    mmio_wdata_i, mmio_wstrb_i);
          REG_IMAGE_GEOMETRY:
            cfg_geometry_q <= merge_wstrb32(cfg_geometry_q, mmio_wdata_i,
                                            mmio_wstrb_i);
          default: begin end
        endcase
      end

      if (clear_event) begin
        done_q <= 1'b0;
        error_q <= 1'b0;
        aborted_q <= 1'b0;
        last_error_q <= ERR_NONE;
        irq_status_q <= 32'd0;
      end

      // A valid START snapshots configuration by preventing further writes.
      if (start_event) begin
        points_written_q <= 32'd0;
        bytes_read_q <= 32'd0;
        bytes_written_q <= 32'd0;
        rd_next_offset_q <= 32'd0;
        rd_req_pending_q <= 1'b0;
        rd_rsp_outstanding_q <= 1'b0;
        rd_word_valid_q <= 1'b0;
        rd_lane_q <= 3'd0;
        wr_req_pending_q <= 1'b0;
        wr_rsp_outstanding_q <= 1'b0;
        point_active_q <= 1'b0;
        done_q <= 1'b0;
        error_q <= 1'b0;
        aborted_q <= 1'b0;
        irq_status_q <= 32'd0;
        last_error_q <= validation_error;
        if (validation_error == ERR_NONE) begin
          command_state_q <= CMD_RUN;
          core_start_o <= 1'b1;
        end else begin
          command_state_q <= CMD_IDLE;
          done_q <= 1'b1;
          error_q <= 1'b1;
          completed_command_q <= cfg_command_id_q;
          irq_status_q <= IRQ_ERROR;
        end
      end

      // Read requests are issued one at a time and a response is never dropped.
      if ((command_state_q == CMD_RUN) && !rd_req_pending_q &&
          !rd_rsp_outstanding_q && !rd_word_valid_q &&
          (rd_next_offset_q < VGA_BYTES) && !terminal_event) begin
        rd_req_pending_q <= 1'b1;
        rd_req_addr_q <= cfg_input_addr_q + {32'd0, rd_next_offset_q};
      end
      if (rd_req_fire) begin
        rd_req_pending_q <= 1'b0;
        rd_rsp_outstanding_q <= 1'b1;
        rd_next_offset_q <= rd_next_offset_q + 32'd8;
      end
      if (rd_rsp_fire) begin
        rd_rsp_outstanding_q <= 1'b0;
        if ((dma_rd_rsp_resp_i == 2'b00) &&
            (command_state_q == CMD_RUN)) begin
          rd_word_q <= dma_rd_rsp_data_i;
          rd_word_valid_q <= 1'b1;
          rd_lane_q <= 3'd0;
        end
      end
      if (pixel_fire) begin
        bytes_read_q <= bytes_read_q + 32'd1;
        if (rd_lane_q == 3'd7) begin
          rd_word_valid_q <= 1'b0;
          rd_lane_q <= 3'd0;
        end else begin
          rd_lane_q <= rd_lane_q + 3'd1;
        end
      end

      // Capture one core point only when the complete DMA writer is idle.
      if (point_fire && !terminal_event) begin
        point_active_q <= 1'b1;
        point_y_q <= core_point_y_uq10p6_i;
        wr_req_pending_q <= 1'b1;
        wr_req_addr_q <= cfg_output_addr_q +
                         ({33'd0, points_written_q[31:1]} << 3);
        if (points_written_q[0] == 1'b0) begin
          // Point byte offset is 2: x in bytes 2..3, y in bytes 4..5.
          wr_req_data_q <= {16'd0, core_point_y_uq10p6_i,
                            core_point_x_uq10p6_i, 16'd0};
          wr_req_strb_q <= 8'h3c;
          write_kind_q <= WR_POINT_SINGLE;
        end else begin
          // Point byte offset is 6: x is first, y follows in the next beat.
          wr_req_data_q <= {core_point_x_uq10p6_i, 48'd0};
          wr_req_strb_q <= 8'hc0;
          write_kind_q <= WR_POINT_SPLIT_FIRST;
        end
      end

      if (wr_req_fire) begin
        wr_req_pending_q <= 1'b0;
        wr_rsp_outstanding_q <= 1'b1;
      end
      if (wr_rsp_fire) begin
        wr_rsp_outstanding_q <= 1'b0;
        if (dma_wr_rsp_resp_i == 2'b00) begin
          bytes_written_q <= bytes_written_q +
                             {28'd0, byte_count8(wr_req_strb_q)};
          case (write_kind_q)
            WR_POINT_SINGLE: begin
              point_active_q <= 1'b0;
              points_written_q <= points_written_q + 32'd1;
            end
            WR_POINT_SPLIT_FIRST: begin
              if ((command_state_q == CMD_RUN) && !terminal_event) begin
                // Finish y in bytes 0..1 of the following aligned word.
                wr_req_pending_q <= 1'b1;
                wr_req_addr_q <= wr_req_addr_q + 64'd8;
                wr_req_data_q <= {48'd0, point_y_q};
                wr_req_strb_q <= 8'h03;
                write_kind_q <= WR_POINT_SPLIT_SECOND;
              end else begin
                // The first beat was already accepted and may have a memory
                // side effect, but the second beat did not exist before the
                // terminal edge and must never be synthesized afterward.
                point_active_q <= 1'b0;
              end
            end
            WR_POINT_SPLIT_SECOND: begin
              point_active_q <= 1'b0;
              points_written_q <= points_written_q + 32'd1;
            end
            WR_COUNT: begin
              point_active_q <= 1'b0;
              command_state_q <= CMD_IDLE;
              done_q <= 1'b1;
              error_q <= 1'b0;
              aborted_q <= 1'b0;
              last_error_q <= ERR_NONE;
              completed_command_q <= cfg_command_id_q;
              irq_status_q <= irq_status_q | IRQ_DONE;
            end
            default: begin end
          endcase
        end else begin
          point_active_q <= 1'b0;
        end
      end

      // Commit is deliberately a separate, final DMA transaction.
      if ((command_state_q == CMD_RUN) && core_drained_i &&
          !core_point_valid_i && command_dma_quiet && !rd_word_valid_q &&
          (bytes_read_q == VGA_BYTES) && !terminal_event) begin
        command_state_q <= CMD_COMMIT;
        wr_req_pending_q <= 1'b1;
        wr_req_addr_q <= cfg_output_addr_q;
        wr_req_data_q <= {48'd0, points_written_q[15:0]};
        wr_req_strb_q <= 8'h03;
        write_kind_q <= WR_COUNT;
      end

      // Software abort stops new traffic but drains any already-visible request.
      if (abort_event) begin
        command_state_q <= CMD_DRAIN_ABORT;
        aborted_q <= 1'b1;
        rd_word_valid_q <= 1'b0;
        core_abort_o <= 1'b1;
        // A commit request that has not yet handshaken is cancellable. Once
        // accepted, its memory side effect is fabric-owned and ABORT waits for
        // the response instead of pretending it can retract the transaction.
        if ((command_state_q == CMD_COMMIT) && wr_req_pending_q &&
            !wr_rsp_outstanding_q) begin
          wr_req_pending_q <= 1'b0;
          point_active_q <= 1'b0;
        end
        if (!rd_req_pending_q && !rd_rsp_outstanding_q) begin
          rd_req_pending_q <= 1'b0;
        end
        if (!point_active_q && !wr_req_pending_q && !wr_rsp_outstanding_q) begin
          wr_req_pending_q <= 1'b0;
          point_active_q <= 1'b0;
        end
      end

      // Protocol errors abort the core and prevent any later commit request.
      // A failed response to an already accepted count write cannot prove that
      // memory suppressed the side effect; software therefore rejects ERROR.
      if (dma_read_error_event || dma_write_error_event ||
          output_overflow_event) begin
        command_state_q <= CMD_DRAIN_ERROR;
        error_q <= 1'b1;
        aborted_q <= 1'b0;
        rd_word_valid_q <= 1'b0;
        core_abort_o <= 1'b1;
        if (dma_read_error_event) begin
          last_error_q <= ERR_DMA_READ;
        end else if (dma_write_error_event) begin
          last_error_q <= ERR_DMA_WRITE;
        end else begin
          last_error_q <= ERR_OUTPUT_OVERFLOW;
        end
        if (!rd_req_pending_q && !rd_rsp_outstanding_q) begin
          rd_req_pending_q <= 1'b0;
        end
        if (dma_write_error_event) begin
          point_active_q <= 1'b0;
        end
      end

      if ((command_state_q == CMD_DRAIN_ABORT) && command_dma_quiet &&
          core_drained_i) begin
        command_state_q <= CMD_IDLE;
        done_q <= 1'b1;
        error_q <= 1'b0;
        aborted_q <= 1'b1;
        last_error_q <= ERR_NONE;
        completed_command_q <= cfg_command_id_q;
        irq_status_q <= irq_status_q | IRQ_ABORTED;
      end
      if ((command_state_q == CMD_DRAIN_ERROR) && command_dma_quiet &&
          core_drained_i) begin
        command_state_q <= CMD_IDLE;
        done_q <= 1'b1;
        error_q <= 1'b1;
        aborted_q <= 1'b0;
        completed_command_q <= cfg_command_id_q;
        irq_status_q <= irq_status_q | IRQ_ERROR;
      end
    end
  end

`ifndef SYNTHESIS
  logic terminal_drain_q;
  logic allowed_rd_req_q;
  logic allowed_wr_req_q;
  logic [ADDR_WIDTH-1:0] allowed_rd_addr_q;
  logic [ADDR_WIDTH-1:0] allowed_wr_addr_q;
  logic [63:0] allowed_wr_data_q;
  logic [7:0] allowed_wr_strb_q;

  // Safety invariants: count bytes are protected until the final commit.
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      terminal_drain_q <= 1'b0;
      allowed_rd_req_q <= 1'b0;
      allowed_wr_req_q <= 1'b0;
      allowed_rd_addr_q <= '0;
      allowed_wr_addr_q <= '0;
      allowed_wr_data_q <= '0;
      allowed_wr_strb_q <= '0;
    end else begin
      if (terminal_drain_q) begin
        assert (!dma_rd_req_valid_o || allowed_rd_req_q)
          else $error("new DMA read request appeared after a terminal event");
        assert (!dma_wr_req_valid_o || allowed_wr_req_q)
          else $error("new DMA write request appeared after a terminal event");
        if (dma_rd_req_valid_o) begin
          assert (dma_rd_req_addr_o == allowed_rd_addr_q)
            else $error("DMA read request changed while terminal traffic drained");
        end
        if (dma_wr_req_valid_o) begin
          assert (dma_wr_req_addr_o == allowed_wr_addr_q &&
                  dma_wr_req_data_o == allowed_wr_data_q &&
                  dma_wr_req_strb_o == allowed_wr_strb_q)
            else $error("DMA write request changed while terminal traffic drained");
        end
      end
      if (terminal_event) begin
        terminal_drain_q <= 1'b1;
        allowed_rd_req_q <= dma_rd_req_valid_o && !rd_req_fire;
        allowed_wr_req_q <= dma_wr_req_valid_o && !wr_req_fire;
        allowed_rd_addr_q <= dma_rd_req_addr_o;
        allowed_wr_addr_q <= dma_wr_req_addr_o;
        allowed_wr_data_q <= dma_wr_req_data_o;
        allowed_wr_strb_q <= dma_wr_req_strb_o;
      end else if (start_event || (command_state_q == CMD_IDLE)) begin
        terminal_drain_q <= 1'b0;
        allowed_rd_req_q <= 1'b0;
        allowed_wr_req_q <= 1'b0;
      end else if (terminal_drain_q) begin
        if (!dma_rd_req_valid_o || rd_req_fire) begin
          allowed_rd_req_q <= 1'b0;
        end
        if (!dma_wr_req_valid_o || wr_req_fire) begin
          allowed_wr_req_q <= 1'b0;
        end
      end

      if (dma_wr_req_valid_o && (dma_wr_req_addr_o ==
          cfg_output_addr_q[ADDR_WIDTH-1:0]) &&
          ((dma_wr_req_strb_o & 8'h03) != 8'h00)) begin
        assert (write_kind_q == WR_COUNT)
          else $error("point DMA write touched count bytes");
      end
      if ((write_kind_q == WR_COUNT) && dma_wr_req_valid_o) begin
        assert (core_drained_i && !point_active_q)
          else $error("count commit issued before the core drained");
      end
    end
  end
`endif

endmodule

`default_nettype wire
