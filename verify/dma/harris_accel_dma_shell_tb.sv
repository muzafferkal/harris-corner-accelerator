`default_nettype none

module harris_accel_dma_shell_tb;
  localparam logic [63:0] INPUT_BASE  = 64'h0000_0000_0000_1000;
  localparam logic [63:0] OUTPUT_BASE = 64'h0000_0000_0008_0000;
  localparam int unsigned VGA_BYTES = 307200;

  logic clk;
  logic rst_n;

  logic mmio_valid;
  logic mmio_write;
  logic [7:0] mmio_addr;
  logic [31:0] mmio_wdata;
  logic [3:0] mmio_wstrb;
  logic mmio_ready;
  logic [31:0] mmio_rdata;
  logic mmio_error;
  logic irq;

  logic core_start;
  logic core_abort;
  logic signed [63:0] core_threshold;
  logic [15:0] core_command_id;
  logic core_pixel_valid;
  logic core_pixel_ready;
  logic [7:0] core_pixel;
  logic core_point_valid;
  logic core_point_ready;
  logic [15:0] core_point_x;
  logic [15:0] core_point_y;
  logic core_scan_finished;
  logic core_drained;

  logic rd_req_valid;
  logic rd_req_ready;
  logic [63:0] rd_req_addr;
  logic rd_rsp_valid;
  logic rd_rsp_ready;
  logic [63:0] rd_rsp_data;
  logic [1:0] rd_rsp_resp;

  logic wr_req_valid;
  logic wr_req_ready;
  logic [63:0] wr_req_addr;
  logic [63:0] wr_req_data;
  logic [7:0] wr_req_strb;
  logic wr_rsp_valid;
  logic wr_rsp_ready;
  logic [1:0] wr_rsp_resp;

  logic [7:0] memory [0:1048575];
  int unsigned cycle_count;
  int unsigned core_pixel_count;
  int unsigned core_point_index;
  int unsigned write_request_count;
  int unsigned write_response_count;
  int unsigned count_write_count;
  int unsigned dma_read_request_count;
  logic fake_core_active;
  logic stall_count_request;
  logic inject_read_error;
  logic force_collision_point;
  logic stall_write_response;
  logic delayed_write_response_pending;

  harris_accel_dma_shell dut (
    .clk_i(clk),
    .rst_ni(rst_n),
    .mmio_valid_i(mmio_valid),
    .mmio_write_i(mmio_write),
    .mmio_addr_i(mmio_addr),
    .mmio_wdata_i(mmio_wdata),
    .mmio_wstrb_i(mmio_wstrb),
    .mmio_ready_o(mmio_ready),
    .mmio_rdata_o(mmio_rdata),
    .mmio_error_o(mmio_error),
    .irq_o(irq),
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
    .core_drained_i(core_drained),
    .dma_rd_req_valid_o(rd_req_valid),
    .dma_rd_req_ready_i(rd_req_ready),
    .dma_rd_req_addr_o(rd_req_addr),
    .dma_rd_rsp_valid_i(rd_rsp_valid),
    .dma_rd_rsp_ready_o(rd_rsp_ready),
    .dma_rd_rsp_data_i(rd_rsp_data),
    .dma_rd_rsp_resp_i(rd_rsp_resp),
    .dma_wr_req_valid_o(wr_req_valid),
    .dma_wr_req_ready_i(wr_req_ready),
    .dma_wr_req_addr_o(wr_req_addr),
    .dma_wr_req_data_o(wr_req_data),
    .dma_wr_req_strb_o(wr_req_strb),
    .dma_wr_rsp_valid_i(wr_rsp_valid),
    .dma_wr_rsp_ready_o(wr_rsp_ready),
    .dma_wr_rsp_resp_i(wr_rsp_resp)
  );

  always #5 clk = ~clk;

  assign rd_req_ready = (cycle_count % 7) != 2;
  assign wr_req_ready = !(
      stall_count_request && wr_req_valid &&
      (wr_req_addr == OUTPUT_BASE) && (wr_req_strb == 8'h03)) &&
      ((cycle_count % 5) != 1);
  assign core_pixel_ready = fake_core_active && ((cycle_count % 11) != 3);

  always_comb begin
    if (force_collision_point) begin
      core_point_valid = fake_core_active;
      core_point_x = 16'h1112;
      core_point_y = 16'h1314;
    end else begin
      core_point_valid = fake_core_active && (core_pixel_count == VGA_BYTES) &&
                         (core_point_index < 3);
      case (core_point_index)
        0: begin core_point_x = 16'h0102; core_point_y = 16'h0304; end
        1: begin core_point_x = 16'h0506; core_point_y = 16'h0708; end
        default: begin core_point_x = 16'h090a; core_point_y = 16'h0b0c; end
      endcase
    end
    core_scan_finished = fake_core_active && (core_pixel_count == VGA_BYTES);
    core_drained = !fake_core_active ||
                   ((core_pixel_count == VGA_BYTES) &&
                    (core_point_index == 3));
  end

  // Fake Harris core checks the exact little-endian input byte stream.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fake_core_active <= 1'b0;
      core_pixel_count <= 0;
      core_point_index <= 0;
    end else begin
      if (core_start) begin
        fake_core_active <= 1'b1;
        core_pixel_count <= 0;
        core_point_index <= 0;
        assert (core_threshold == 64'sd8000000000);
        assert (core_command_id == 16'hcafe);
      end
      if (core_abort) begin
        fake_core_active <= 1'b0;
      end
      if (core_pixel_valid && core_pixel_ready) begin
        assert (core_pixel == core_pixel_count[7:0])
          else $fatal(1, "pixel mismatch at %0d: got %02x",
                      core_pixel_count, core_pixel);
        core_pixel_count <= core_pixel_count + 1;
      end
      if (core_point_valid && core_point_ready) begin
        core_point_index <= core_point_index + 1;
      end
    end
  end

  // One-cycle-latency read responder, with response held until accepted.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rd_rsp_valid <= 1'b0;
      rd_rsp_data <= 64'd0;
      rd_rsp_resp <= 2'b00;
      dma_read_request_count <= 0;
    end else begin
      if (rd_rsp_valid && rd_rsp_ready) begin
        rd_rsp_valid <= 1'b0;
      end
      if (rd_req_valid && rd_req_ready) begin
        assert (!rd_rsp_valid);
        assert (rd_req_addr[2:0] == 3'b000);
        rd_rsp_data <= {memory[rd_req_addr + 7], memory[rd_req_addr + 6],
                        memory[rd_req_addr + 5], memory[rd_req_addr + 4],
                        memory[rd_req_addr + 3], memory[rd_req_addr + 2],
                        memory[rd_req_addr + 1], memory[rd_req_addr + 0]};
        rd_rsp_resp <= inject_read_error ? 2'b10 : 2'b00;
        rd_rsp_valid <= 1'b1;
        dma_read_request_count <= dma_read_request_count + 1;
      end
    end
  end

  // One-cycle-latency write responder.  Requests update only enabled bytes.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_rsp_valid <= 1'b0;
      wr_rsp_resp <= 2'b00;
      delayed_write_response_pending <= 1'b0;
      write_request_count <= 0;
      write_response_count <= 0;
      count_write_count <= 0;
    end else begin
      if (wr_rsp_valid && wr_rsp_ready) begin
        wr_rsp_valid <= 1'b0;
        write_response_count <= write_response_count + 1;
      end
      if (delayed_write_response_pending && !stall_write_response &&
          !wr_rsp_valid) begin
        wr_rsp_resp <= 2'b00;
        wr_rsp_valid <= 1'b1;
        delayed_write_response_pending <= 1'b0;
      end
      if (wr_req_valid && wr_req_ready) begin
        assert (!wr_rsp_valid);
        assert (!delayed_write_response_pending);
        assert (wr_req_addr[2:0] == 3'b000);
        if ((wr_req_addr == OUTPUT_BASE) && ((wr_req_strb & 8'h03) != 0)) begin
          assert (core_point_index == 3);
          assert (write_response_count == 4)
            else $fatal(1, "count preceded a point write response");
          assert (memory[OUTPUT_BASE] == 8'ha5 &&
                  memory[OUTPUT_BASE + 1] == 8'ha5)
            else $fatal(1, "count bytes changed before commit");
          count_write_count <= count_write_count + 1;
        end else begin
          assert (memory[OUTPUT_BASE] == 8'ha5 &&
                  memory[OUTPUT_BASE + 1] == 8'ha5)
            else $fatal(1, "point write corrupted count bytes");
        end
        for (int unsigned byte_index = 0; byte_index < 8; byte_index++) begin
          if (wr_req_strb[byte_index]) begin
            memory[wr_req_addr + byte_index] <=
                wr_req_data[byte_index*8 +: 8];
          end
        end
        if (stall_write_response) begin
          delayed_write_response_pending <= 1'b1;
          wr_rsp_valid <= 1'b0;
        end else begin
          wr_rsp_resp <= 2'b00;
          wr_rsp_valid <= 1'b1;
        end
        write_request_count <= write_request_count + 1;
      end
    end
  end

  task automatic mmio_write32(input logic [7:0] address,
                              input logic [31:0] value);
    @(negedge clk);
    mmio_valid = 1'b1;
    mmio_write = 1'b1;
    mmio_addr = address;
    mmio_wdata = value;
    mmio_wstrb = 4'hf;
    #1;
    assert (mmio_ready && !mmio_error)
      else $fatal(1, "MMIO write rejected at %02x", address);
    @(negedge clk);
    mmio_valid = 1'b0;
    mmio_write = 1'b0;
    mmio_addr = 8'd0;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
  endtask

  task automatic mmio_write32_expect_error(input logic [7:0] address,
                                            input logic [31:0] value);
    @(negedge clk);
    mmio_valid = 1'b1;
    mmio_write = 1'b1;
    mmio_addr = address;
    mmio_wdata = value;
    mmio_wstrb = 4'hf;
    #1;
    assert (mmio_ready && mmio_error)
      else $fatal(1, "MMIO write unexpectedly accepted at %02x", address);
    @(negedge clk);
    mmio_valid = 1'b0;
    mmio_write = 1'b0;
    mmio_addr = 8'd0;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
  endtask

  task automatic mmio_read32(input logic [7:0] address,
                             output logic [31:0] value);
    @(negedge clk);
    mmio_valid = 1'b1;
    mmio_write = 1'b0;
    mmio_addr = address;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
    #1;
    assert (mmio_ready && !mmio_error)
      else $fatal(1, "MMIO read rejected at %02x", address);
    value = mmio_rdata;
    @(negedge clk);
    mmio_valid = 1'b0;
    mmio_addr = 8'd0;
  endtask

  task automatic configure_valid_command;
    logic [63:0] threshold_value;
    threshold_value = 64'd8000000000;
    mmio_write32(8'h1c, 32'h0000_cafe);
    mmio_write32(8'h20, INPUT_BASE[31:0]);
    mmio_write32(8'h24, INPUT_BASE[63:32]);
    mmio_write32(8'h28, OUTPUT_BASE[31:0]);
    mmio_write32(8'h2c, OUTPUT_BASE[63:32]);
    mmio_write32(8'h30, 32'd8);
    mmio_write32(8'h34, threshold_value[31:0]);
    mmio_write32(8'h38, threshold_value[63:32]);
    mmio_write32(8'h3c, 32'h01e0_0280);
  endtask

  logic [31:0] read_value;
  int unsigned requests_before_invalid;
  int unsigned writes_before_collision;
  int unsigned write_responses_before_collision;
  int unsigned reads_before_collision;

  initial begin
    clk = 1'b0;
    rst_n = 1'b0;
    mmio_valid = 1'b0;
    mmio_write = 1'b0;
    mmio_addr = 8'd0;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
    stall_count_request = 1'b0;
    inject_read_error = 1'b0;
    force_collision_point = 1'b0;
    stall_write_response = 1'b0;
    for (int unsigned index = 0; index < VGA_BYTES; index++) begin
      memory[INPUT_BASE + index] = index[7:0];
    end
    for (int unsigned index = 0; index < 64; index++) begin
      memory[OUTPUT_BASE + index] = 8'ha5;
    end

    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    mmio_read32(8'h00, read_value);
    assert (read_value == 32'h4841_5252);
    mmio_read32(8'h08, read_value);
    assert ((read_value & 32'h7f) == 32'h7f);
    // The transaction tag is explicitly 16-bit. Never silently truncate an
    // invalid software value written through the 32-bit MMIO aperture.
    mmio_write32_expect_error(8'h1c, 32'h0001_cafe);
    mmio_read32(8'h1c, read_value);
    assert (read_value == 32'd0);
    configure_valid_command();
    mmio_write32(8'h14, 32'h7);
    mmio_write32(8'h0c, 32'h1);

    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000000) @(posedge clk);
        $fatal(1, "successful command timed out");
      end
    join_any
    disable fork;

    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3f) == 32'h32)
      else $fatal(1, "unexpected successful status %08x", read_value);
    mmio_read32(8'h44, read_value);
    assert (read_value == 3);
    mmio_read32(8'h48, read_value);
    assert (read_value == VGA_BYTES);
    mmio_read32(8'h4c, read_value);
    assert (read_value == 14);
    assert (dma_read_request_count == VGA_BYTES / 8);
    assert (write_request_count == 5);
    assert (write_response_count == 5);
    assert (count_write_count == 1);

    assert ({memory[OUTPUT_BASE + 1], memory[OUTPUT_BASE]} == 16'd3);
    assert ({memory[OUTPUT_BASE + 3], memory[OUTPUT_BASE + 2]} == 16'h0102);
    assert ({memory[OUTPUT_BASE + 5], memory[OUTPUT_BASE + 4]} == 16'h0304);
    assert ({memory[OUTPUT_BASE + 7], memory[OUTPUT_BASE + 6]} == 16'h0506);
    assert ({memory[OUTPUT_BASE + 9], memory[OUTPUT_BASE + 8]} == 16'h0708);
    assert ({memory[OUTPUT_BASE + 11], memory[OUTPUT_BASE + 10]} == 16'h090a);
    assert ({memory[OUTPUT_BASE + 13], memory[OUTPUT_BASE + 12]} == 16'h0b0c);

    mmio_write32(8'h18, 32'h7);
    assert (!irq);
    mmio_write32(8'h0c, 32'h4);

    // Invalid alignment must complete as an error without issuing DMA.
    requests_before_invalid = dma_read_request_count;
    mmio_write32(8'h20, INPUT_BASE[31:0] + 1);
    mmio_write32(8'h0c, 32'h1);
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h26) == 32'h26);
    mmio_read32(8'h40, read_value);
    assert (read_value == 1);
    assert (dma_read_request_count == requests_before_invalid);
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);

    // A software abort drains any accepted request and never commits count.
    memory[OUTPUT_BASE] = 8'ha5;
    memory[OUTPUT_BASE + 1] = 8'ha5;
    configure_valid_command();
    mmio_write32(8'h0c, 32'h1);
    wait (core_pixel_count > 100);
    mmio_write32(8'h0c, 32'h2);
    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "abort did not quiesce");
      end
    join_any
    disable fork;
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3a) == 32'h3a)
      else $fatal(1, "unexpected abort status %08x", read_value);
    assert (memory[OUTPUT_BASE] == 8'ha5 &&
            memory[OUTPUT_BASE + 1] == 8'ha5);

    // Collide ABORT with the successful response of an odd point's first
    // split beat. The accepted first beat drains, but the not-yet-existing
    // second beat must not be synthesized on the terminal edge.
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);
    for (int unsigned index = 0; index < 16; index++) begin
      memory[OUTPUT_BASE + index] = 8'ha5;
    end
    configure_valid_command();
    writes_before_collision = write_request_count;
    write_responses_before_collision = write_response_count;
    mmio_write32(8'h0c, 32'h1);
    wait (wr_rsp_valid && wr_rsp_ready && (wr_req_strb == 8'hc0));
    @(negedge clk);
    mmio_valid = 1'b1;
    mmio_write = 1'b1;
    mmio_addr = 8'h0c;
    mmio_wdata = 32'h2;
    mmio_wstrb = 4'hf;
    #1;
    assert (mmio_ready && !mmio_error && wr_rsp_valid && wr_rsp_ready &&
            (wr_req_strb == 8'hc0))
      else $fatal(1, "failed to align ABORT with split-first response");
    @(posedge clk);
    #1;
    assert (!wr_req_valid)
      else $fatal(1, "split-second request synthesized after ABORT");
    @(negedge clk);
    mmio_valid = 1'b0;
    mmio_write = 1'b0;
    mmio_addr = 8'd0;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "split-response collision abort did not quiesce");
      end
    join_any
    disable fork;
    assert (write_request_count == writes_before_collision + 2)
      else $fatal(1, "unexpected write synthesized after split collision");
    assert (write_response_count == write_responses_before_collision + 2);
    assert (memory[OUTPUT_BASE] == 8'ha5 &&
            memory[OUTPUT_BASE + 1] == 8'ha5);
    assert (memory[OUTPUT_BASE + 8] == 8'ha5 &&
            memory[OUTPUT_BASE + 9] == 8'ha5)
      else $fatal(1, "split-second y beat reached memory after ABORT");
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3a) == 32'h3a)
      else $fatal(1, "unexpected split-collision status %08x", read_value);

    // Abort while the split-first response is delayed, then release that
    // already accepted response. Its later success must not create the y beat
    // after the command has entered terminal drain.
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);
    for (int unsigned index = 0; index < 16; index++) begin
      memory[OUTPUT_BASE + index] = 8'ha5;
    end
    configure_valid_command();
    writes_before_collision = write_request_count;
    write_responses_before_collision = write_response_count;
    mmio_write32(8'h0c, 32'h1);
    wait (write_response_count == write_responses_before_collision + 1);
    @(negedge clk);
    stall_write_response = 1'b1;
    wait (wr_req_valid && wr_req_ready && (wr_req_strb == 8'hc0));
    @(posedge clk);
    #1;
    assert (delayed_write_response_pending && !wr_rsp_valid)
      else $fatal(1, "split-first response was not delayed");
    mmio_write32(8'h0c, 32'h2);
    stall_write_response = 1'b0;
    wait (wr_rsp_valid && wr_rsp_ready);
    @(posedge clk);
    #1;
    assert (!wr_req_valid)
      else $fatal(1, "late split response synthesized a post-abort y beat");
    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "delayed split-response abort did not quiesce");
      end
    join_any
    disable fork;
    assert (write_request_count == writes_before_collision + 2);
    assert (write_response_count == write_responses_before_collision + 2);
    assert (memory[OUTPUT_BASE + 8] == 8'ha5 &&
            memory[OUTPUT_BASE + 9] == 8'ha5)
      else $fatal(1, "late split response wrote the second point y word");
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3a) == 32'h3a)
      else $fatal(1, "unexpected delayed split-abort status %08x", read_value);

    // Collide a read-error response with a core point handshake. The point is
    // consumed under the command being killed, but no point DMA request may
    // be created after the error is known.
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);
    memory[OUTPUT_BASE] = 8'ha5;
    memory[OUTPUT_BASE + 1] = 8'ha5;
    configure_valid_command();
    writes_before_collision = write_request_count;
    write_responses_before_collision = write_response_count;
    reads_before_collision = dma_read_request_count;
    inject_read_error = 1'b1;
    mmio_write32(8'h0c, 32'h1);
    wait (rd_rsp_valid && rd_rsp_ready && (rd_rsp_resp != 2'b00));
    @(negedge clk);
    inject_read_error = 1'b0;
    force_collision_point = 1'b1;
    #1;
    assert (rd_rsp_valid && rd_rsp_ready && (rd_rsp_resp != 2'b00) &&
            core_point_valid && core_point_ready)
      else $fatal(1, "failed to align read error with point handshake");
    @(posedge clk);
    #1;
    assert (!wr_req_valid)
      else $fatal(1, "point DMA request synthesized after read error");
    @(negedge clk);
    force_collision_point = 1'b0;
    fork
      begin
        while (!irq) begin
          @(posedge clk);
          #1;
          assert (!wr_req_valid)
            else $fatal(1, "write request appeared while draining read error");
        end
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "read-error collision did not quiesce");
      end
    join_any
    disable fork;
    assert (dma_read_request_count == reads_before_collision + 1);
    assert (write_request_count == writes_before_collision)
      else $fatal(1, "read-error collision created a write request");
    assert (write_response_count == write_responses_before_collision);
    assert (memory[OUTPUT_BASE] == 8'ha5 &&
            memory[OUTPUT_BASE + 1] == 8'ha5);
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3f) == 32'h36)
      else $fatal(1, "unexpected read-error status %08x", read_value);
    mmio_read32(8'h40, read_value);
    assert (read_value == 6);

    // Collide ABORT with the edge that would otherwise create WR_COUNT from
    // RUN's drained/quiet condition. No count request existed before this
    // edge, so the abort path has no count transaction to drain.
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);
    memory[OUTPUT_BASE] = 8'ha5;
    memory[OUTPUT_BASE + 1] = 8'ha5;
    configure_valid_command();
    writes_before_collision = write_request_count;
    write_responses_before_collision = write_response_count;
    mmio_write32(8'h0c, 32'h1);
    wait (core_drained && dut.command_dma_quiet &&
          (dut.bytes_read_q == VGA_BYTES) && !wr_req_valid);
    @(negedge clk);
    mmio_valid = 1'b1;
    mmio_write = 1'b1;
    mmio_addr = 8'h0c;
    mmio_wdata = 32'h2;
    mmio_wstrb = 4'hf;
    #1;
    assert (mmio_ready && !mmio_error && core_drained &&
            dut.command_dma_quiet && (dut.bytes_read_q == VGA_BYTES) &&
            !wr_req_valid)
      else $fatal(1, "failed to align ABORT with count creation edge");
    @(posedge clk);
    #1;
    assert (!wr_req_valid)
      else $fatal(1, "count request synthesized after simultaneous ABORT");
    @(negedge clk);
    mmio_valid = 1'b0;
    mmio_write = 1'b0;
    mmio_addr = 8'd0;
    mmio_wdata = 32'd0;
    mmio_wstrb = 4'd0;
    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "count-creation collision abort did not quiesce");
      end
    join_any
    disable fork;
    assert (write_request_count == writes_before_collision + 4)
      else $fatal(1, "count request escaped simultaneous ABORT");
    assert (write_response_count == write_responses_before_collision + 4);
    assert (memory[OUTPUT_BASE] == 8'ha5 &&
            memory[OUTPUT_BASE + 1] == 8'ha5)
      else $fatal(1, "count bytes changed on count-creation collision");
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3a) == 32'h3a)
      else $fatal(1, "unexpected count-creation collision status %08x",
                  read_value);

    // An unaccepted final count request remains cancellable. Stall only that
    // request, abort in COMMIT, and prove it disappears without a count store.
    mmio_write32(8'h18, 32'h7);
    mmio_write32(8'h0c, 32'h4);
    memory[OUTPUT_BASE] = 8'ha5;
    memory[OUTPUT_BASE + 1] = 8'ha5;
    stall_count_request = 1'b1;
    configure_valid_command();
    mmio_write32(8'h0c, 32'h1);
    wait (wr_req_valid && (wr_req_addr == OUTPUT_BASE) &&
          (wr_req_strb == 8'h03));
    mmio_write32(8'h0c, 32'h2);
    stall_count_request = 1'b0;
    fork
      begin
        wait (irq);
      end
      begin
        repeat (1000) @(posedge clk);
        $fatal(1, "commit-phase abort did not quiesce");
      end
    join_any
    disable fork;
    mmio_read32(8'h10, read_value);
    assert ((read_value & 32'h3a) == 32'h3a)
      else $fatal(1, "unexpected commit-abort status %08x", read_value);
    assert (memory[OUTPUT_BASE] == 8'ha5 &&
            memory[OUTPUT_BASE + 1] == 8'ha5);

    $display("PASS: DMA/MMIO shell, count-last, terminal collisions, abort/error drains");
    $finish;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cycle_count <= 0;
    end else begin
      cycle_count <= cycle_count + 1;
    end
  end

endmodule

`default_nettype wire
