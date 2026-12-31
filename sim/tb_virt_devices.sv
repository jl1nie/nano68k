// Test of rtl/system/virt_devices.sv. Contract: docs/system/m138k-devices.md. +seed +n
`timescale 1ns/1ps
module tb_virt_devices;
`ifdef FAST
  localparam int NS = 29, NUM = 17, DEN = 27, HZ = 33_750_000;
`else
  localparam int NS = 40, NUM = 0, DEN = 1, HZ = 25_000_000;
`endif
  logic clk = 0, rst_n = 0; always #5 clk = !clk;
  logic dev_reset = 0, dev_valid = 0, dev_write = 0, dev_rom = 0, dev_ack, dev_err, x_valid, x_ack = 0, x_err = 0; logic [31:0] dev_addr = 0, dev_wdata = 0, dev_rdata, x_rdata = 0; logic [3:0] dev_be = 15;
  logic [31:0] irq[1:6]; logic [2:0] ipl_n; logic drained = 1, key_down = 0, overlay, restart, stopped, panicked; logic [15:0] keys = 16'h8005; logic [7:0] progress;
  virt_devices #(.NS(NS), .NUM(NUM), .DEN(DEN), .CLOCK_HZ(HZ), .RAM_BYTES(32'h0200_0000)) dut(.*);
  longint cyc = 0; always @(posedge clk) cyc <= cyc + 1;
  int seed = 1, n = 20000, xs = 0; logic x_on = 1;
  // the rest of the machine: answers after a random time
  int xw = 0; always @(posedge clk) begin
    x_ack <= 0; x_err <= 0; x_rdata <= $urandom;
    if (x_valid && !x_ack && !x_err) begin if (xw == 0) begin xs++; xw = $urandom_range(4); if (dev_addr[4]) x_err <= 1; else begin x_ack <= 1; x_rdata <= dev_addr ^ 32'h5555AAAA; end end else xw--; end
  end
  always @(posedge clk) if (rst_n && dev_ack && dev_err) $fatal(1, "ack and err");

  // one access as bus040 makes it; ends in the clock in which the CPU sees TA
  logic [31:0] v; logic e; longint c0, c1;
  task automatic go(logic w, logic [31:0] x, logic [31:0] d, logic [3:0] be = 15);
    @(negedge clk); dev_valid = 1; dev_write = w; dev_addr = x; dev_wdata = d; dev_be = be; c0 = cyc;
    do begin @(negedge clk); if (cyc - c0 > 100) $fatal(1, "no answer at %h", x); end while (!dev_ack && !dev_err);
    v = dev_rdata; e = dev_err; c1 = cyc;
    @(negedge clk); if (dev_ack || dev_err) $fatal(1, "answer longer than a clock at %h", x);
    dev_valid = 0; dev_addr = $urandom; dev_wdata = $urandom; dev_be = 4'($urandom); check_ipl("at the acknowledge");
  endtask
  task automatic wr(logic [31:0] x, logic [31:0] d); go(1, x, d); if (e) $fatal(1, "write error at %h", x); endtask
  task automatic rd(logic [31:0] x, logic [31:0] want); go(0, x, 0); if (e || v !== want) $fatal(1, "read %h: got %h, want %h", x, v, want); endtask

  // interrupt model
  logic [31:0] en[1:6]; logic [1:0] tirq = 0; logic watch = 1;
  function automatic logic [31:0] act(int i); return (i == 6 ? {irq[6][31:2], tirq} : irq[i]) & en[i]; endfunction
  function automatic int level(); level = 0; for (int i = 1; i <= 6; i++) if (act(i) != 0) level = i; endfunction
  task automatic check_ipl(string s); if (watch && int'(~ipl_n & 3'd7) != level()) $fatal(1, "level %0d, want %0d %s", ~ipl_n & 7, level(), s); endtask

  // time model: base + ns of the clocks since; the read is taken between c0 and c1
  localparam longint DAY = 32'h1000, T = 32'hFF006000;
  longint base[2], since[2];
  function automatic longint at(int k, longint c); return base[k] + (c - since[k]) * NS + ((c - since[k]) * NUM) / DEN; endfunction
  longint t; logic [31:0] lo;
  task automatic read_time(int k);
    longint a0, a1;
    go(0, T + k * DAY, 0); lo = v; a0 = c0; a1 = c1; go(0, T + k * DAY + 4, 0); t = {v, lo};
    if (t < at(k, a0) - 1 || t > at(k, a1) + 1) $fatal(1, "clock %0d reads %0d, want %0d to %0d", k, t, at(k, a0), at(k, a1));
  endtask
  task automatic set_time(int k, longint x);
    wr(T + k * DAY + 4, x[63:32]); wr(T + k * DAY, x[31:0]); base[k] = x; since[k] = c1;
  endtask
  longint due, c; int i, d, pick;
  task automatic alarm(int k, longint x); wr(T + k * DAY + 12, x[63:32]); wr(T + k * DAY + 8, x[31:0]); endtask
  // start an alarm d ns from now and check when level 6 rises
  task automatic try_alarm(int k, longint d);
    longint a0;
    tirq = 0; watch = 0; wr(32'hFF005010, 3); en[6] |= 3; for (int j = 1; j <= 6; j++) irq[j] = 0; wr(T + k * DAY + 16, 1);
    repeat (3) @(negedge clk); if (ipl_n != 7) $fatal(1, "interrupt before the alarm");
    wr(T + k * DAY + 12, 32'((at(k, cyc + 6) + d) >> 32));
    due = at(k, cyc + 3) + d; if (due[63:32] != 32'((at(k, cyc) + d) >> 32)) due[31:0] = due[31:0]; wr(T + k * DAY + 12, due[63:32]); due = at(k, cyc + 3) + d; if (due < 0) due = 0;
    alarm(k, due); a0 = c1;
    if (due > at(k, cyc + 2)) rd(T + k * DAY + 24, 1);
    while (ipl_n == 7) begin @(negedge clk); if (at(k, cyc) > due + 100 * NS && cyc > a0 + 100) $fatal(1, "alarm %0d ns ahead does not come", d); end
    if (at(k, cyc) < due) $fatal(1, "alarm early");
    if (at(k, cyc) > due + 5 * (NS + 1) && cyc > a0 + 4) $fatal(1, "alarm late: %0d ns, %0d clocks after the start", at(k, cyc) - due, cyc - a0);
    if (ipl_n != 1) $fatal(1, "alarm on level %0d", ~ipl_n & 7);
    tirq[k] = 1; watch = 1; rd(32'hFF005004, 32'(1) << k); rd(T + k * DAY + 24, 0); rd(T + k * DAY + 8, due[31:0]); rd(T + k * DAY + 12, due[63:32]);
    repeat (20) @(negedge clk); check_ipl("alarm held");
    pick = $urandom_range(2);                       // inside case it would be drawn again for every branch
    case (pick)
      0: begin tirq = 0; wr(T + k * DAY + 28, 0); end
      1: begin tirq = 0; wr(T + k * DAY + 16, 0); tirq[k] = 1; wr(T + k * DAY + 16, 1); tirq = 0; wr(T + k * DAY + 28, 32'hFFFFFFFF); end
      2: begin wr(T + k * DAY + 20, 0); tirq = 0; wr(T + k * DAY + 28, 0); end
    endcase
    repeat (20) @(negedge clk); check_ipl("alarm cleared");
  endtask
  task automatic reset_all; @(negedge clk); rst_n = 0; repeat (4) @(negedge clk); rst_n = 1; for (int j = 1; j <= 6; j++) en[j] = 0; tirq = 0; base[0] = 0; base[1] = 0; since[0] = cyc; since[1] = cyc; endtask

  initial begin
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", n)); void'($urandom(seed)); for (int j = 1; j <= 6; j++) irq[j] = 0;
    reset_all(); read_time(0); read_time(1);
    // map and sizes
    rd(32'hFF009000, 1); rd(32'hFF009010, "N848"); rd(32'hFF009014, 1); rd(32'hFF009018, HZ); rd(32'hFF00901C, 32'h02000000); rd(32'hFF009028, 32'h8005); rd(32'hFF009FFC, 0);
    rd(32'hFF009024, 1); wr(32'hFF009020, 32'h1234A7); rd(32'hFF009020, 32'hA7); if (progress != 8'hA7) $fatal(1, "progress");
    for (int j = 0; j < 10; j++) if (j != 8) begin rd(32'hFF000FE0 + 32'(j) * 4096, 0); go(1, 32'hFF000024 + 32'(j) * 4096, 0, 4'($urandom_range(14))); if (!e) $fatal(1, "narrow write accepted"); end
    for (int j = 0; j < 8; j++) begin go(0, 32'hFF009020, 0, j < 4 ? 4'd1 << j : j < 6 ? 4'd3 << (2 * (j - 4)) : 4'd0); if (!e) $fatal(1, "narrow read accepted"); end
    go(1, 32'hFF009024, 0, 4'b0001); rd(32'hFF009024, 1); go(1, 32'hFF000010, 32'hFFFFFFFF, 4'b0011); irq[1] = 1; repeat (3) @(negedge clk); check_ipl("after a refused enable"); irq[1] = 0;
    foreach (irq[j]) begin
      automatic logic [31:0] y[6] = '{32'hFF008000, 32'hFF00A000, 32'hFF00F004, 32'hFF010000, 32'hFF020008, 32'hFFFF0010}; d = xs;
      go(j[0], y[j-1], 5, 4'($urandom)); if (xs != d + 1 || e != y[j-1][4] || !e && !j[0] && v !== (y[j-1] ^ 32'h5555AAAA)) $fatal(1, "other address %h", y[j-1]);
    end
    dev_rom = 1; d = xs; go(0, 32'hFF000004, 0); if (xs != d + 1) $fatal(1, "ROM read stays here"); dev_rom = 0;
    wr(32'hFF009024, 1); rd(32'hFF009024, 1); wr(32'hFF009024, 0); if (overlay) $fatal(1, "overlay"); wr(32'hFF009024, 1); rd(32'hFF009024, 0);
    // interrupt controllers, random
    for (int j = 0; j < n; j++) begin
      i = $urandom_range(6, 1); d = $urandom_range(3) == 0 ? $urandom : 1 << $urandom_range(31);
      pick = $urandom_range(7);
      case (pick)
        0, 1: begin @(negedge clk); irq[i] ^= d & (i == 6 ? ~32'd3 : ~0); repeat (2) @(negedge clk); check_ipl("after an input"); end
        2: if ($urandom_range(3) == 0) begin en[i] = 0; wr(32'hFF000008 + 32'(i-1) * 4096, $urandom); end
        3: begin en[i] &= ~d; wr(32'hFF00000C + 32'(i-1) * 4096, d); end
        4: begin en[i] |= d; wr(32'hFF000010 + 32'(i-1) * 4096, d); end
        5: rd(32'hFF000000 + 32'(i-1) * 4096, $countones(act(i)));
        6: rd(32'hFF000004 + 32'(i-1) * 4096, act(i));
        7: wr(32'hFF000000 + 32'(i-1) * 4096 + 32'($urandom_range(1)) * 4, $urandom);
      endcase
    end
    for (int j = 1; j <= 6; j++) begin irq[j] = 0; en[j] = 0; wr(32'hFF000008 + 32'(j-1) * 4096, 0); end
    // clocks
    read_time(0); read_time(1); set_time(1, 64'd1_798_700_000_000_000_000); read_time(1); read_time(0);
    for (int j = 0; j < 400; j++) begin repeat ($urandom_range(60)) @(negedge clk); read_time($urandom_range(1)); end
    set_time(0, 64'h5_FFFF_F000); for (int j = 0; j < 60; j++) read_time(0); if (t[63:32] != 6) $fatal(1, "no wrap");
    for (int j = 0; j < 40; j++) begin set_time(j % 2, 64'h3_FFFF_FFFF - 64'(j * NS / 2)); read_time(j % 2); end   // wrap between the halves
    set_time(0, 64'h6_0000_0000);
    go(0, T, 0); lo = v; go(0, T + DAY, 0); set_time(1, 64'h77_0000_0000); go(0, T + 4, 0); if (v !== 6) $fatal(1, "held half lost");
    foreach (irq[j]) try_alarm(j % 2, 0);
    for (int j = 0; j < 300; j++) try_alarm($urandom_range(1), $urandom_range(3) == 0 ? -longint'($urandom_range(5000)) : longint'($urandom_range(6000)));
    for (int j = 0; j < 20; j++) begin set_time(j % 2, 64'h8_FFFF_FFFF - 64'($urandom_range(3000, 1000))); try_alarm(j % 2, longint'($urandom_range(5000))); end
    // an alarm that is stopped, that is replaced, and that fires while disabled
    alarm(0, at(0, cyc) + 2000); wr(T + 20, 0); rd(T + 24, 0); repeat (200) @(negedge clk); check_ipl("after a stopped alarm");
    alarm(0, at(0, cyc) + 1000); alarm(0, at(0, cyc) + 9000); repeat (60) @(negedge clk); check_ipl("after a replaced alarm"); rd(T + 24, 1); wr(T + 20, 0);
    wr(T + 16, 0); alarm(0, 0); repeat (6) @(negedge clk); check_ipl("while disabled"); tirq[0] = 1; wr(T + 16, 1); rd(32'hFF005004, 1);
    // the RESET instruction
    wr(32'hFF000010, 5); en[1] = 5; irq[1] = 1; repeat (3) @(negedge clk);
    @(negedge clk); dev_reset = 1; repeat (512) @(negedge clk); dev_reset = 0; for (int j = 1; j <= 6; j++) en[j] = 0; tirq = 0; irq[1] = 0;
    check_ipl("after RESET"); read_time(0); read_time(1); rd(32'hFF009024, 0); rd(T + 16, 0); rd(T + 24, 0); rd(32'hFF009020, 0);
    // no drift over a million clocks
    repeat (1_000_000) @(posedge clk); read_time(0); read_time(1);
    // commands: the access stays open until everything is sent
    for (int j = 1; j <= 3; j++) begin
      wr(32'hFF009004, 0); wr(32'hFF009004, 4); if (restart || stopped) $fatal(1, "unknown command");
      drained = 0; @(negedge clk); dev_valid = 1; dev_write = 1; dev_addr = 32'hFF009004; dev_wdata = 32'(j); dev_be = 15;
      repeat (50) begin @(negedge clk); if (dev_ack || dev_err || restart || stopped) $fatal(1, "command %0d does not wait", j); end
      drained = 1; repeat (3) @(negedge clk);
      if (j == 1 ? !restart || stopped : restart || !stopped || panicked != (j == 3)) $fatal(1, "command %0d", j);
      repeat (50) begin @(negedge clk); if (dev_ack || dev_err || j != 1 && restart) $fatal(1, "command %0d ends", j); end
      if (j != 1) begin key_down = 1; @(negedge clk); key_down = 0; repeat (2) @(negedge clk); if (!restart) $fatal(1, "key ignored"); end
      dev_valid = 0; reset_all(); if (restart || stopped || !overlay) $fatal(1, "after the restart"); read_time(1); wr(32'hFF009024, 0);
    end
    $display("PASS seed %0d at %0d Hz: %0d clocks", seed, HZ, cyc); $finish;
  end
endmodule
