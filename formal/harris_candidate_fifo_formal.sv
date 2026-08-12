module harris_candidate_fifo_formal;
  localparam int WIDTH = 8;
  localparam int DEPTH = 4;
  localparam int PTR_BITS = $clog2(DEPTH);

  (* gclk *) logic clk;
  logic rst_n = 1'b0;
  (* anyseq *) logic clear;
  (* anyseq *) logic in_valid;
  (* anyseq *) logic [WIDTH-1:0] in_data;
  (* anyseq *) logic out_ready;

  logic in_ready;
  logic out_valid;
  logic [WIDTH-1:0] out_data;
  logic empty;
  logic full;
  logic [PTR_BITS:0] occupancy;

  harris_candidate_fifo #(
    .WIDTH(WIDTH),
    .DEPTH(DEPTH)
  ) dut (
    .clk,
    .rst_n,
    .clear,
    .in_valid,
    .in_ready,
    .in_data,
    .out_valid,
    .out_ready,
    .out_data,
    .empty,
    .full,
    .occupancy
  );

  logic [WIDTH-1:0] reference_slot_0;
  logic [WIDTH-1:0] reference_slot_1;
  logic [WIDTH-1:0] reference_slot_2;
  logic [WIDTH-1:0] reference_slot_3;
  logic [PTR_BITS-1:0] reference_read_pointer = '0;
  logic [PTR_BITS-1:0] reference_write_pointer = '0;
  logic [PTR_BITS:0] reference_count = '0;
  logic past_valid = 1'b0;

  wire push = in_valid && in_ready;
  wire pop = out_valid && out_ready;

  function automatic logic [WIDTH-1:0] reference_front(
      input logic [PTR_BITS-1:0] pointer
  );
    begin
      case (pointer)
        2'd0: reference_front = reference_slot_0;
        2'd1: reference_front = reference_slot_1;
        2'd2: reference_front = reference_slot_2;
        default: reference_front = reference_slot_3;
      endcase
    end
  endfunction

  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    rst_n <= 1'b1;

    if (!rst_n || clear) begin
      reference_read_pointer <= '0;
      reference_write_pointer <= '0;
      reference_count <= '0;
    end else begin
      if (push) begin
        case (reference_write_pointer)
          2'd0: reference_slot_0 <= in_data;
          2'd1: reference_slot_1 <= in_data;
          2'd2: reference_slot_2 <= in_data;
          default: reference_slot_3 <= in_data;
        endcase
        reference_write_pointer <= reference_write_pointer + 1'b1;
      end
      if (pop) begin
        reference_read_pointer <= reference_read_pointer + 1'b1;
      end
      case ({push, pop})
        2'b10: reference_count <= reference_count + 1'b1;
        2'b01: reference_count <= reference_count - 1'b1;
        default: reference_count <= reference_count;
      endcase
    end

    if (past_valid && rst_n) begin
      assert (occupancy == reference_count);
      assert (empty == (reference_count == 0));
      assert (full == (reference_count == DEPTH));
      assert (in_ready == (reference_count != DEPTH));
      assert (out_valid == (reference_count != 0));
      assert (reference_count <= DEPTH);
      if (reference_count != 0) begin
        // This compares the DUT against an independent reference queue and
        // therefore proves FIFO ordering, including simultaneous push/pop.
        assert (out_data == reference_front(reference_read_pointer));
      end
    end

    if (past_valid &&
        $past(rst_n && !clear && out_valid && !out_ready) &&
        rst_n && !clear) begin
      assert (out_valid);
      assert (out_data == $past(out_data));
    end

    cover (past_valid && rst_n && occupancy == DEPTH);
    cover (past_valid && rst_n && push && pop);
    cover (past_valid && rst_n &&
           reference_read_pointer == 0 &&
           reference_write_pointer == 0 &&
           reference_count != 0);
  end
endmodule
