// 64-bit time in ns with one alarm; used as timer and as clock of day. Registers: docs/system/m138k-devices.md
// One clock lasts NS + NUM/DEN ns: 40 at 25 MHz, 29 + 17/27 at 33.75 MHz.
module clock_ns #(parameter int NS = 40, NUM = 0, DEN = 1) (
  input  logic        clk, rst_n, reset, go, we,    // reset: everything but the time; go: one clock per access
  input  logic [4:2]  a,
  input  logic [31:0] d,
  output logic [31:0] q,
  output logic        irq
);
  localparam int W = $clog2(DEN + NUM + 1);
  logic [63:0] now, alarm; logic [31:0] held, now_high, alarm_high; logic [W-1:0] part;
  logic running, pending, enable, reached, settle;  // reached is one clock old; settle: it is from before a change
  wire wr = go && we, set_time = wr && a == 0, set_alarm = wr && a == 2;
  wire carry = part + W'(NUM) >= W'(DEN);
  wire fire = running && reached && !settle;
  assign irq = pending && enable;
  always_comb case (a)
    0: q = now[31:0];
    1: q = held;
    2: q = alarm[31:0];
    3: q = alarm_high;
    4: q = {31'd0, enable};
    6: q = {31'd0, running};
    default: q = 0;
  endcase
  always_ff @(posedge clk) begin
    part <= carry ? part + W'(NUM) - W'(DEN) : part + W'(NUM);
    now <= set_time ? {now_high, d} : now + 64'(NS) + 64'(carry);
    if (go && !we && a == 0) held <= now[63:32];
    if (wr && a == 1) now_high <= d;
    if (wr && a == 3) alarm_high <= d;
    if (set_alarm) alarm <= {alarm_high, d};
    if (wr && a == 4) enable <= d[0];
    reached <= now >= alarm;
    settle <= set_time || set_alarm;
    if (fire || (wr && a == 5)) running <= 0;
    if (set_alarm) running <= 1;
    if (wr && a == 7) pending <= 0;
    if (fire && !(wr && a == 5)) pending <= 1;
    if (reset || !rst_n) begin running <= 0; pending <= 0; enable <= 0; settle <= 1; alarm <= 0; alarm_high <= 0; end
    if (!rst_n) begin now <= 0; part <= 0; held <= 0; now_high <= 0; end
  end
endmodule
