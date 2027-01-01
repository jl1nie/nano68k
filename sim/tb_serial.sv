// Test of rtl/system/serial.sv behind virt_devices.sv. Contract: docs/system/m138k-devices.md. +seed +n
`timescale 1ns/1ps
module tb_serial;
`ifdef FAST
  localparam int HZ = 33_750_000, DIV = 293;
`else
  localparam int HZ = 25_000_000, DIV = 217;
`endif
  logic clk = 0, rst_n = 0; always #5 clk = !clk;
  logic dev_reset = 0, dev_valid = 0, dev_write = 0, dev_ack, dev_err, x_valid; logic [31:0] dev_addr = 0, dev_wdata = 0, dev_rdata, x_rdata; logic [3:0] dev_be = 15;
  logic [31:0] irq[1:6]; logic [2:0] ipl_n; logic x_ack, x_err, s_irq, idle, restart, stopped; logic rxd = 1, txd;
  always_comb begin for (int i = 1; i <= 6; i++) irq[i] = 0; irq[5][0] = s_irq; end
  virt_devices #(.CLOCK_HZ(HZ)) devices(.clk, .rst_n, .dev_reset, .dev_valid, .dev_write, .dev_rom(1'b0), .dev_addr, .dev_wdata, .dev_be, .dev_ack, .dev_err, .dev_rdata,
    .x_valid, .x_ack, .x_err, .x_rdata, .irq, .ipl_n, .drained(idle), .keys(16'd0), .key_down(1'b0), .overlay(), .restart, .stopped, .panicked(), .progress());
  serial #(.CLOCK_HZ(HZ)) dut(.clk, .rst_n, .dev_reset, .sel(x_valid && dev_addr[31:12] == 20'hFF020), .we(dev_write), .addr(dev_addr[11:0]), .be(dev_be), .wdata(dev_wdata),
    .ack(x_ack), .err(x_err), .rdata(x_rdata), .irq(s_irq), .idle, .rxd, .txd,
    .lk_on(1'b0), .lk_put(1'b0), .lk_req(1'b0), .lk_put_data(8'd0), .lk_data(8'd0),
    .lk_rx(), .lk_lost(), .lk_sent(), .lk_fifo(), .lk_busy(), .lk_reset(), .lk_rx_data(), .lk_fifo_data());
  longint cyc = 0; always @(posedge clk) cyc <= cyc + 1;
  int seed = 1, n = 3000;

  // one access as bus040 makes it
  logic [31:0] v; logic e;
  task automatic go(logic w, logic [31:0] x, logic [31:0] d, logic [3:0] be = 15);
    longint c0;
    @(negedge clk); dev_valid = 1; dev_write = w; dev_addr = x; dev_wdata = d; dev_be = be; c0 = cyc;
    do begin @(negedge clk); if (cyc - c0 > 100) $fatal(1, "no answer at %h", x); end while (!dev_ack && !dev_err);
    v = dev_rdata; e = dev_err;
    @(negedge clk); if (dev_ack || dev_err) $fatal(1, "answer longer than a clock at %h", x);
    dev_valid = 0; dev_addr = $urandom; dev_wdata = $urandom; dev_be = 4'($urandom);
  endtask
  localparam logic [31:0] S = 32'hFF020000;
  task automatic wr(int o, logic [31:0] d); go(1, S + o, d); if (e) $fatal(1, "write error at %h", o); endtask
  task automatic rd(int o); go(0, S + o, 0); if (e) $fatal(1, "read error at %h", o); endtask
  task automatic want(int o, logic [31:0] x, string what); rd(o); if (v !== x) $fatal(1, "%s: offset %0h is %h, want %h", what, o, v, x); endtask
  task automatic level(int l, string what); repeat (4) @(negedge clk); if (int'(~ipl_n & 3'd7) != l) $fatal(1, "%s: level %0d, want %0d", what, ~ipl_n & 7, l); endtask

  // the other end: receiver that checks the length of every bit in clocks, and sender with a speed error
  int div = DIV, frames = 0; logic [7:0] got[$]; logic listen = 1;
  initial forever begin
    logic [7:0] b; logic [9:0] f;
    @(negedge clk); if (listen && !txd) begin
      for (int i = 0; i < 10; i++) for (int k = 0; k < div; k++) begin
        if (i != 0 || k != 0) @(negedge clk);
        if (k == 0) f[i] = txd; else if (txd !== f[i]) $fatal(1, "bit %0d of a frame changes after %0d of %0d clocks", i, k, div);
      end
      if (f[0] || !f[9]) $fatal(1, "start or stop bit wrong: %b", f);
      b = f[8:1]; got.push_back(b); frames++;
    end
  end
  task automatic send(logic [7:0] b, real speed = 1.0, logic stop = 1);
    real t; t = 10.0 * div / speed;
    rxd = 0; #t; for (int i = 0; i < 8; i++) begin rxd = b[i]; #t; end rxd = stop; #t; rxd = 1;
  endtask
  task automatic drain(string what); longint c0; c0 = cyc; while (!idle) begin @(negedge clk); if (cyc - c0 > 300 * 11 * div) $fatal(1, "%s: never idle", what); end repeat (3) @(negedge clk); endtask

  logic [7:0] q[$], tq[$], b; int k, first, sent, taken, depth, pick, peak; logic rx_done; real sp;
  initial begin
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", n)); void'($urandom(seed));
    repeat (4) @(negedge clk); rst_n = 1; repeat (2) @(negedge clk);
    // registers and sizes
    want(12, DIV, "speed after reset"); want(8, 0, "enable"); want(4, 6, "status"); want(0, 0, "empty FIFO"); want(4, 6, "after an empty read");
    for (int o = 16; o < 4096; o = o * 2 + 4) begin wr(o, 32'hFFFFFFFF); want(o, 0, "unused offset"); end want(8, 0, "enable changed from elsewhere"); want(12, DIV, "speed changed from elsewhere");
    for (int j = 0; j < 15; j++) begin go(1, S + 8, 3, 4'(j)); if (!e) $fatal(1, "narrow write accepted"); go(0, S, 0, 4'(j)); if (!e) $fatal(1, "narrow read accepted"); go(1, S, 65, 4'(j)); if (!e) $fatal(1, "narrow send accepted"); end
    want(8, 0, "after narrow writes"); want(4, 6, "after narrow sends");
    wr(8, 32'hFFFFFFFF); want(8, 3, "enable"); wr(8, 0);
    foreach (irq[j]) begin k = j == 1 ? 0 : j == 2 ? 15 : j == 3 ? 16 : j == 4 ? 17 : j == 5 ? 32'h1FFFF : DIV; wr(12, k); want(12, k[15:0] < 16 ? 16 : 32'(k[15:0]), "speed"); end
    go(1, 32'hFF005000 - 32'h1000 + 16, 1);        // level 5, input 0
    // send FIFO: full, dropped, half full
    wr(8, 2); level(5, "send FIFO empty"); q = {};
    for (int j = 0; j < 257; j++) begin b = 8'($urandom); wr(0, {24'($urandom), b}); q.push_back(b); end   // one is already in the shifter
    want(4, 0, "send FIFO full"); level(0, "send FIFO full"); wr(0, 8'h99); wr(0, 8'h98);
    while (frames < 127) @(negedge clk); repeat (div / 2) @(negedge clk); level(0, "129 bytes left");       // 1 in the shifter, 129 in the FIFO
    while (frames < 128) @(negedge clk); repeat (div / 2) @(negedge clk); level(5, "128 bytes left"); rd(4); if (v[2]) $fatal(1, "idle too early");
    drain("full FIFO"); if (got != q) $fatal(1, "%0d bytes sent, want %0d, or wrong content", got.size(), q.size()); want(4, 6, "after sending"); wr(8, 0); level(0, "disabled");
    // receive FIFO: content, overrun
    q = {}; wr(8, 1); level(0, "nothing received");
    for (int j = 0; j < 258; j++) begin
      b = 8'($urandom); send(b, j % 2 ? 1.02 : 0.98); if (j < 256) q.push_back(b);
      if (j == 0) level(5, "byte received"); if (j == 255) want(4, 7, "receive FIFO full");
    end
    want(4, 15, "overrun"); wr(4, 32'h17); want(4, 15, "other bits do not clear it"); wr(4, 8); want(4, 7, "overrun cleared");
    foreach (q[j]) begin want(0, {24'd0, q[j]}, "received byte"); end want(4, 6, "after reading"); want(0, 0, "empty again"); level(0, "all read");
    // an error in the clock in which its bit is cleared stays: try every clock around the end of a frame
    wr(12, 16); div = 16; for (int j = 0; j < 256; j++) send(8'(j));
    first = -1; for (int j = 0; j < 40; j++) begin    // when does a read see the error?
      @(negedge clk); fork send(8'h55); begin repeat (135 + j) @(negedge clk); rd(4); end join
      if (v[3] && first < 0) first = j; if (v[3] != (first >= 0)) $fatal(1, "overrun comes and goes"); wr(4, 8); want(4, 7, "overrun cleared");
    end
    if (first < 1) $fatal(1, "overrun not found");
    for (int j = 0; j < 40; j++) begin                // a clear one clock before that is in the error's own clock
      @(negedge clk); fork send(8'h55); begin repeat (135 + j) @(negedge clk); wr(4, 8); end join
      rd(4); if (v[3] != (j < first)) $fatal(1, "overrun %0d after a clear at %0d, error seen from %0d", v[3], j, first); wr(4, 8); want(4, 7, "overrun cleared");
    end
    for (int j = 0; j < 256; j++) want(0, j, "kept byte");
    // a read around the arrival gives nothing or the byte, never something else
    for (int j = 0; j < 40; j++) begin
      b = 8'(j + 1); @(negedge clk); fork send(b); begin repeat (135 + j) @(negedge clk); rd(0); end join
      if (v == 0) rd(0); if (v !== {24'd0, b}) $fatal(1, "read at the arrival gives %h, want %h", v, b); want(4, 6, "after a read at the arrival");
    end
    // framing error, break, glitches, start bits that follow at once
    wr(12, DIV); div = DIV;
    send(8'hC3, 1, 0); #(10.0 * div); want(4, 8'h17, "framing error"); want(0, 8'hC3, "byte with a framing error"); wr(4, 8); want(4, 8'h16, "framing stays"); wr(4, 16); want(4, 6, "framing cleared");
    rxd = 0; #(10.0 * div * 45); want(4, 8'h17, "break"); want(0, 0, "break"); want(4, 8'h16, "one byte for a break"); rxd = 1; #(10.0 * div * 3); wr(4, 16); want(4, 6, "after a break");
    for (int j = 1; j < 20; j++) begin rxd = 0; #(10.0 * div * j / 42.0); rxd = 1; #(10.0 * div * 1.5); end want(4, 6, "glitches"); send(8'h5A); repeat (4) @(negedge clk); want(0, 8'h5A, "after glitches");
    // speeds
    for (int j = 0; j < 12; j++) begin
      div = j < 2 ? 16 : j < 4 ? 17 : j == 4 ? 2604 : $urandom_range(400, 16); wr(12, div); got = {}; q = {}; depth = j == 4 ? 3 : 24;
      for (int m = 0; m < depth; m++) begin b = 8'($urandom); q.push_back(b); wr(0, b); end
      fork begin sp = j % 2 ? 1.02 : 0.98; foreach (q[m]) send(q[m], sp); end drain("speed"); join
      repeat (4) @(negedge clk); if (got != q) $fatal(1, "sent at %0d", div); foreach (q[m]) want(0, {24'd0, q[m]}, "received at another speed"); want(4, 6, "errors at another speed");
    end
    // both ways at random, driven by interrupts; the reader pauses for up to 200 bytes
    div = 20; wr(12, div); got = {}; q = {}; tq = {}; rx_done = 0; sent = 0; taken = 0; wr(8, 1);
    fork
      begin for (int m = 0; m < n; m++) begin logic [7:0] c; c = 8'($urandom); q.push_back(c); send(c, 1.0 + (real'($urandom_range(40)) - 20) / 1000); if ($urandom_range(20) == 0) #(10.0 * $urandom_range(3000)); end rx_done = 1; end
      while (sent < n || taken < n) begin
        wr(8, sent < n ? 3 : 1);
        while (ipl_n == 7 && !(rx_done && taken == n)) begin @(negedge clk); if (cyc > 100_000_000) $fatal(1, "stuck: %0d sent, %0d taken", sent, taken); end
        rd(4); if (v[4:3] != 0) $fatal(1, "error bits %b", v[4:3]);
        if (!v[0] && !(sent < n && v[1])) $fatal(1, "interrupt without a reason");
        if (v[1] && sent < n) for (int m = $urandom_range(300, 1); m > 0 && sent < n; m--) begin rd(4); if (!v[1]) break; b = 8'($urandom); tq.push_back(b); wr(0, b); sent++; end
        pick = 0; do begin rd(4); if (v[0]) begin rd(0); if (v !== {24'd0, q[taken]}) $fatal(1, "byte %0d is %h, want %h", taken, v, q[taken]); taken++; pick++; v = 1; end end while (v[0]);
        if (pick > peak) peak = pick;
        repeat ($urandom_range($urandom_range(3) == 0 ? 200 * 200 : 2000)) @(negedge clk);
      end
    join
    drain("traffic"); if (got != tq) $fatal(1, "random traffic: %0d of %0d bytes sent, or wrong", got.size(), tq.size()); if (n >= 1000 && peak < 64) $fatal(1, "reader never paused: %0d", peak);
    // RESET: the rest is still sent, reception starts anew
    wr(8, 3); got = {}; q = {}; for (int m = 0; m < 40; m++) begin b = 8'($urandom); q.push_back(b); wr(0, b); end
    send(1); send(2, 1, 0); repeat ($urandom_range(300)) @(negedge clk); dev_reset = 1; repeat (512) @(negedge clk); dev_reset = 0; level(0, "after RESET");
    rd(4); if (v[4:3] != 0 || v[0] || v[2]) $fatal(1, "status %b after RESET", v[4:0]); want(8, 0, "enable after RESET"); want(12, 20, "speed after RESET"); want(0, 0, "FIFO after RESET");
    drain("RESET"); if (got != q) $fatal(1, "RESET lost bytes: %0d of %0d sent", got.size(), q.size()); send(8'h77); repeat (4) @(negedge clk); want(0, 8'h77, "after RESET");
    // the reset command waits for the last stop bit
    got = {}; q = {}; for (int m = 0; m < 30; m++) begin b = 8'($urandom); q.push_back(b); wr(0, b); end
    @(negedge clk); dev_valid = 1; dev_write = 1; dev_addr = 32'hFF009004; dev_wdata = 1; dev_be = 15;
    while (!restart) begin @(negedge clk); if (dev_ack || dev_err) $fatal(1, "command answered"); if (cyc > 200_000_000) $fatal(1, "no restart"); end
    repeat (2) @(negedge clk); if (got != q) $fatal(1, "restart after %0d of %0d bytes", got.size(), q.size());
    dev_valid = 0; rst_n = 0; repeat (3) @(negedge clk); rst_n = 1; div = DIV; want(12, DIV, "speed after a restart"); want(4, 6, "status after a restart");
    $display("PASS seed %0d at %0d Hz: %0d clocks, %0d bytes each way, up to %0d waiting", seed, HZ, cyc, n, peak); $finish;
  end
endmodule
