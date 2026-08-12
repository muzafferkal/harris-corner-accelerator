module harris_candidate_fifo #(
  parameter int WIDTH = 256,
  parameter int DEPTH = 256,
  localparam int PTR_BITS = (DEPTH >= 2) ? $clog2(DEPTH) : 1
) (
  input  logic             clk,
  input  logic             rst_n,
  input  logic             clear,
  input  logic             in_valid,
  output logic             in_ready,
  input  logic [WIDTH-1:0] in_data,
  output logic             out_valid,
  input  logic             out_ready,
  output logic [WIDTH-1:0] out_data,
  output logic             empty,
  output logic             full,
  output logic [PTR_BITS:0] occupancy
);
  logic [WIDTH-1:0] storage [0:DEPTH-1];
  logic [PTR_BITS-1:0] read_pointer;
  logic [PTR_BITS-1:0] write_pointer;

  logic push;
  logic pop;

  initial begin : validate_parameters
    if (DEPTH < 2) begin
      $fatal(1, "harris_candidate_fifo DEPTH must be at least two");
    end
    if ((DEPTH & (DEPTH - 1)) != 0) begin
      $fatal(1, "harris_candidate_fifo DEPTH must be a power of two");
    end
  end

  assign empty = (occupancy == 0);
  assign full = (occupancy == DEPTH);
  assign in_ready = !full;
  assign out_valid = !empty;
  assign out_data = storage[read_pointer];
  assign push = in_valid && in_ready;
  assign pop = out_valid && out_ready;

  always_ff @(posedge clk) begin
    if (!rst_n || clear) begin
      read_pointer <= '0;
      write_pointer <= '0;
      occupancy <= '0;
    end else begin
      if (push) begin
        storage[write_pointer] <= in_data;
        write_pointer <= write_pointer + 1'b1;
      end
      if (pop) begin
        read_pointer <= read_pointer + 1'b1;
      end
      case ({push, pop})
        2'b10: occupancy <= occupancy + 1'b1;
        2'b01: occupancy <= occupancy - 1'b1;
        default: occupancy <= occupancy;
      endcase
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk) begin
    if (rst_n && !clear) begin
      assert (!(push && full));
      assert (!(pop && empty));
      assert (occupancy <= DEPTH);
    end
  end
`endif
endmodule
