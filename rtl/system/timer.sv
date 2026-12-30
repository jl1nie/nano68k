// Cycle counter and periodic tick. Registers: docs/system/nano.md
module timer #(parameter logic [31:0] HZ = 16_200_000) (
  input logic clk, reset, go, we, input logic [3:1] a, input logic [15:0] d,   // go: one clock per access
  output logic [15:0] q, output logic irq
);
  logic [31:0] count = 0, period, left; logic [15:0] count_low, high;
  logic pending, missed, enable;
  wire wr = go && we, tick = left == 1;
  assign irq = pending && enable;
  always_comb case (a)
    0: q = count[31:16];
    1: q = count_low;
    2: q = HZ[31:16];
    3: q = HZ[15:0];
    4: q = period[31:16];
    5: q = period[15:0];
    6: q = {14'b0, missed, pending};
    default: q = {15'b0, enable};
  endcase
  always_ff @(posedge clk) begin
    count <= count + 1'b1;                       // not affected by reset
    if (go && !we && a == 0) count_low <= count[15:0];
    if (left != 0) left <= tick ? period : left - 1'b1;
    if (wr && a == 4) high <= d;
    if (wr && a == 5) begin period <= {high, d}; left <= {high, d}; end
    if (wr && a == 7) enable <= d[0];
    // A tick beside a clear is a new one.
    pending <= tick || (pending && !(wr && a == 6 && d[0]));
    missed <= (tick && pending && !(wr && a == 6 && d[0])) || (missed && !(wr && a == 6 && d[1]));
    if (reset) begin period <= 0; left <= 0; high <= 0; pending <= 0; missed <= 0; enable <= 0; end
  end
endmodule
