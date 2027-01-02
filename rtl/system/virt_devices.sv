// The virt68k devices of the 138K: interrupt controllers, timer, clock of day and control, on the device port of bus040.
// Accesses to other addresses go on to the x_ port. Contract: docs/system/m138k-devices.md
module virt_devices #(
  parameter int NS = 40, NUM = 0, DEN = 1,          // length of a clock in ns: NS + NUM/DEN
  parameter logic [31:0] CLOCK_HZ = 25_000_000, RAM_BYTES = 32'h0800_0000
) (
  input  logic        clk, rst_n, dev_reset,        // dev_reset: the CPU's RESET instruction
  input  logic        dev_valid, dev_write, dev_rom,
  input  logic [31:0] dev_addr, dev_wdata,
  input  logic [3:0]  dev_be,
  output logic        dev_ack, dev_err,
  output logic [31:0] dev_rdata,
  // everything else
  output logic        x_valid,
  input  logic        x_ack, x_err,
  input  logic [31:0] x_rdata,
  // interrupts: levels. Level 6 inputs 0 and 1 are the clocks here
  input  logic [31:0] irq [1:6],
  output logic [2:0]  ipl_n,
  // control
  input  logic        drained,                      // everything is sent and no DMA is running
  input  logic [15:0] keys,
  input  logic        key_down,                     // restarts a stopped machine
  output logic        overlay, restart, stopped, panicked,
  output logic [7:0]  progress
);
  wire here = !dev_rom && dev_addr[31:16] == 16'hFF00 && dev_addr[15:12] != 8 && dev_addr[15:12] <= 9;
  wire [3:0] page = dev_addr[15:12];
  wire reg_ok = dev_addr[11:5] == 0;                // the goldfish devices have eight registers
  wire reset = !rst_n || dev_reset;
  logic ack, err; logic [31:0] data;
  // A command holds its access open, so the CPU stops at that instruction.
  wire command = dev_write && page == 9 && dev_addr[11:0] == 12'h004 && dev_wdata >= 1 && dev_wdata <= 3;
  wire first = dev_valid && here && !ack && !err && !stopped && !restart;
  wire bad = dev_be != 4'hF;
  wire go = first && !bad && !command;
  assign x_valid = dev_valid && !here;

  logic [31:0] q_int, q_time, q_day, q_ctl, lines [1:6]; logic irq_time, irq_day;
  always_comb begin
    lines = irq;
    lines[6][1:0] = {irq_day, irq_time};
  end
  intc controllers(.clk, .reset, .go(go && page < 6 && reg_ok), .we(dev_write), .n(page[2:0]), .a(dev_addr[4:2]), .d(dev_wdata), .q(q_int),
    .irq(lines), .ipl_n);
  clock_ns #(.NS(NS), .NUM(NUM), .DEN(DEN)) timer(.clk, .rst_n, .reset(dev_reset), .go(go && page == 6 && reg_ok), .we(dev_write),
    .a(dev_addr[4:2]), .d(dev_wdata), .q(q_time), .irq(irq_time));
  clock_ns #(.NS(NS), .NUM(NUM), .DEN(DEN)) day(.clk, .rst_n, .reset(dev_reset), .go(go && page == 7 && reg_ok), .we(dev_write),
    .a(dev_addr[4:2]), .d(dev_wdata), .q(q_day), .irq(irq_day));

  wire ctl = go && page == 9 && dev_write;
  always_comb case (dev_addr[11:0])
    12'h000: q_ctl = 1;
    12'h010: q_ctl = 32'h4E38_3438;
    12'h014: q_ctl = 1;
    12'h018: q_ctl = CLOCK_HZ;
    12'h01C: q_ctl = RAM_BYTES;
    12'h020: q_ctl = {24'd0, progress};
    12'h024: q_ctl = {31'd0, overlay};
    12'h028: q_ctl = {16'd0, keys};
    default: q_ctl = 0;
  endcase
  always_ff @(posedge clk) begin
    ack <= go;
    err <= first && bad;
    data <= page == 9 ? q_ctl : !reg_ok ? 32'd0 : page == 6 ? q_time : page == 7 ? q_day : q_int;
    if (ctl && dev_addr[11:0] == 12'h020) progress <= dev_wdata[7:0];
    if (ctl && dev_addr[11:0] == 12'h024 && !dev_wdata[0]) overlay <= 0;
    if (first && !bad && command && drained) begin
      if (dev_wdata == 1) restart <= 1; else begin stopped <= 1; panicked <= dev_wdata == 3; end
    end
    if (stopped && key_down) restart <= 1;
    if (reset) begin ack <= 0; err <= 0; progress <= 0; end
    if (!rst_n) begin overlay <= 1; restart <= 0; stopped <= 0; panicked <= 0; end
  end
  assign dev_ack = ack || (x_valid && x_ack);
  assign dev_err = err || (x_valid && x_err);
  assign dev_rdata = x_valid ? x_rdata : data;
endmodule
