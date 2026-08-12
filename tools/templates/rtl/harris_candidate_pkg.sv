package harris_candidate_pkg;
  // One candidate occupies exactly four 64-bit SRAM words.  Unused bits must
  // be zero so X-propagation and software trace comparison remain useful.
  localparam int CANDIDATE_MEANINGFUL_BITS = 253;
  localparam int CANDIDATE_BITS = 256;
  localparam int X_LSB          = 0;
  localparam int X_MSB          = 9;
  localparam int Y_LSB          = 10;
  localparam int Y_MSB          = 18;
  localparam int X_NUM_LSB      = 19;
  localparam int X_NUM_MSB      = 72;
  localparam int X_DEN_LSB      = 73;
  localparam int X_DEN_MSB      = 126;
  localparam int X_NEG_BIT      = 127;
  localparam int Y_NUM_LSB      = 128;
  localparam int Y_NUM_MSB      = 181;
  localparam int Y_DEN_LSB      = 182;
  localparam int Y_DEN_MSB      = 235;
  localparam int Y_NEG_BIT      = 236;
  localparam int COMMAND_LSB    = 237;
  localparam int COMMAND_MSB    = 252;
  localparam int RESERVED_LSB   = 253;
  localparam int RESERVED_MSB   = 255;
endpackage
