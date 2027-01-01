// Memory exerciser on the CPU port: write and verify all of memory, draw a test
// picture, then keep writing and verifying the upper half while video runs.
module mem_test #(parameter int BITS = 21) (
  input logic clk, reset, ready, redraw,       // redraw: level, holds off drawing
  input logic [6:0] words,                     // framebuffer words per line
  input logic [10:0] lines,
  output logic drawn, failed, soaked,          // soaked: one upper-half pass verified
  output logic req, we, output logic [20:0] addr, output logic [3:0] be, output logic [31:0] wdata,
  input logic gnt, rvalid, input logic [31:0] rdata
);
  typedef enum logic [2:0] {FILL, VERIFY, DRAW, SOAK_W, SOAK_R, STOP} state_t;
  state_t state;
  logic [BITS-1:0] at;
  logic [6:0] col; logic [10:0] line;
  logic flip, waiting;
  // Every address bit appears in the data, so aliases are visible.
  wire [31:0] pattern = {~addr[10:0], addr} ^ {32{flip}};
  wire [1:0] shade = col[4:3] ^ {2{line[5]}};
  assign addr = 21'(at);
  assign we = state == FILL || state == DRAW || state == SOAK_W;
  assign be = 4'hf;
  assign wdata = state == DRAW ? {16{shade}} : pattern;
  assign req = ready && !waiting && state != STOP && !(state == DRAW && redraw);
  wire step = we ? (req && gnt) : rvalid;
  wire last = &at;
  always_ff @(posedge clk) begin
    if (req && gnt && !we) waiting <= 1;
    if (rvalid) begin waiting <= 0; if (rdata != pattern) failed <= 1; end
    if (step) begin
      at <= at + 1'b1;
      case (state)
        FILL: if (last) state <= VERIFY;
        VERIFY: if (last) state <= DRAW;
        DRAW: begin
          col <= col + 7'd1;
          if (col == words - 7'd1) begin
            col <= 0; line <= line + 11'd1;
            if (line == lines - 11'd1) begin
              line <= 0; drawn <= 1; state <= SOAK_W; flip <= !flip; at <= {1'b1, {(BITS-1){1'b0}}};
            end
          end
        end
        SOAK_W: if (last) begin state <= SOAK_R; at <= {1'b1, {(BITS-1){1'b0}}}; end
        SOAK_R: if (last) begin state <= SOAK_W; flip <= !flip; soaked <= 1; at <= {1'b1, {(BITS-1){1'b0}}}; end
        default: ;
      endcase
    end
    // A mode change restarts at the picture once no read is outstanding.
    if (redraw && !waiting && !req && drawn || redraw && drawn && step) begin
      state <= DRAW; at <= 0; col <= 0; line <= 0; drawn <= 0;
    end
    if (failed) state <= STOP;
    if (reset) begin
      state <= FILL; at <= 0; col <= 0; line <= 0; flip <= 0; waiting <= 0;
      drawn <= 0; failed <= 0; soaked <= 0;
    end
  end
endmodule
