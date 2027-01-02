// T1 (boards/console138k/hello) at its pins. Contract: docs/system/console138k.md, acceptance.
// +test=boot  built with the default DIVISOR: the bench speaks 115,200 baud by its own clock; reports, frequencies, '?',
//             echo, LED. SECOND makes the measuring window short, so a printed number is edges per window.
// +test=echo +noclocks  built with DIVISOR=16: 64 KB through the echo, then reports in the middle of traffic.
`timescale 1ns/1fs
module tb_hello;
  parameter int SECOND = 100_000;                  // 2 ms
  parameter int DIVISOR = 434;
  logic clk = 0;
  always #10 clk = !clk;
  logic uart_rx = 1;
  wire uart_tx, led;
  logic key_aa13 = 1, key_f4 = 0, card_y13 = 1;
  if (DIVISOR == 434) begin : g_dut
    hello #(.SECOND(SECOND), .BUILD(2701021530)) dut(.*);     // the divisor as the file has it
  end else begin : g_dut
    hello #(.SECOND(SECOND), .DIVISOR(DIVISOR), .BUILD(2701021530)) dut(.*);
  end

  // ---- the PC's side of the serial line
  real bit_in, bit_out;                            // ns a bit: FPGA to PC, PC to FPGA
  byte unsigned got [$];
  initial forever begin
    byte unsigned b;
    @(negedge uart_tx);
    #(bit_in / 2); if (uart_tx !== 0) $fatal(1, "start bit");
    for (int i = 0; i < 8; i++) begin #(bit_in); b[i] = uart_tx; end
    #(bit_in); if (uart_tx !== 1) $fatal(1, "stop bit, byte %h", b);
    got.push_back(b);
  end
  task automatic send(input byte unsigned b);
    uart_rx = 0; #(bit_out);
    for (int i = 0; i < 8; i++) begin uart_rx = b[i]; #(bit_out); end
    uart_rx = 1; #(bit_out);
  endtask
  task automatic take(output byte unsigned b);
    int waited = 0;
    while (got.size() == 0) begin
      #(bit_in); waited++;
      if (waited > 30000 + SECOND * 20 / int'(bit_in) * 2) $fatal(1, "nothing on the serial line");
    end
    b = got.pop_front();
  endtask
  // a line without its CR LF
  task automatic line(output string s);
    byte unsigned b;
    s = "";
    forever begin
      take(b);
      if (b == 8'h0A) return;
      if (b != 8'h0D) s = {s, string'(b)};
      if (s.len() > 100) $fatal(1, "no end of line: %s", s);
    end
  endtask
  task automatic expect_line(input string want);
    string s;
    line(s);
    if (s != want) $fatal(1, "got '%s', want '%s'", s, want);
  endtask
  task automatic frequency(input string name, input real mhz);
    string s, head, want; int n; real near_;
    line(s);
    head = {name, " "};
    if (s.len() < head.len() || s.substr(0, head.len() - 1) != head) $fatal(1, "got '%s', want %s", s, name);
    if ($sscanf(s.substr(head.len(), s.len() - 1), "%d Hz", n) != 1) $fatal(1, "no number in '%s'", s);
    near_ = mhz * 20.0 * SECOND / 1000.0;             // edges in SECOND clocks of 20 ns
    if (n < near_ - 70 || n > near_ + 70) $fatal(1, "%s is %0d, want %0.0f", name, n, near_);
    $display("  %s %0d edges in a window (%0.0f)", name, n, near_);
  endtask
  // the report after its first line, which starts with CR LF
  task automatic report_rest(input bit clocks);
    expect_line("clk50 50000000 Hz reference");
    frequency("clk25", clocks ? 25.0 : 0.0);
    frequency("clk74", clocks ? 74.375 : 0.0);
    frequency("clk371", clocks ? 371.875 : 0.0);
    expect_line(clocks ? "lock25=1 lockvideo=1" : "lock25=0 lockvideo=0");
    expect_line($sformatf("key_aa13=%0d key_f4=%0d card_y13=%0d", key_aa13, key_f4, card_y13));
    expect_line("framing=0 overrun=0 dropped=0");
    expect_line("end");
  endtask
  task automatic report(input bit clocks);
    expect_line("");
    expect_line("nano68k T1 hello, build 2701021530");
    report_rest(clocks);
  endtask

  int blinks = 0; realtime led_at = 0;
  always @(led) if ($realtime > 1_000_000) begin
    if (led_at != 0 && (($realtime - led_at) < SECOND * 10.0 - 30 || ($realtime - led_at) > SECOND * 10.0 + 30))
      $fatal(1, "LED changes after %0.0f ns", $realtime - led_at);
    led_at = $realtime; blinks++;
  end

  string test;
  initial begin
    byte unsigned b;
    void'($value$plusargs("test=%s", test));
    if (test == "boot") begin
      bit_in = 1.0e9 / 115200; bit_out = bit_in;
      report(1);                                          // at start
      #100_000 if (got.size() != 0) $fatal(1, "more than one report at start");
      // each pin on its own, so that two swapped in the report show
      key_aa13 = 0; send("?"); report(1);
      key_aa13 = 1; key_f4 = 1; send("?"); report(1);
      key_f4 = 0; card_y13 = 0; send("?"); report(1);
      fork
        begin send("H"); send(8'h00); send(8'hFF); send(8'h0A); send("!"); end
      join_none
      take(b); if (b != "H") $fatal(1, "echo %h", b);
      take(b); if (b != 8'h00) $fatal(1, "echo %h", b);
      take(b); if (b != 8'hFF) $fatal(1, "echo %h", b);
      take(b); if (b != 8'h0A) $fatal(1, "echo %h", b);
      take(b); if (b != "!") $fatal(1, "echo %h", b);
      #3_000_000 if (got.size() != 0) $fatal(1, "extra bytes");
      if (blinks < 5) $fatal(1, "LED changed %0d times", blinks);
      $display("PASS T1 boot: reports at start and for '?', frequencies, echo, LED, 115200 baud");
    end else begin
      byte unsigned sent [$];
      int n, reports, asked;
      bit_in = 20.0 * DIVISOR; bit_out = bit_in * 0.998;   // the PC a little faster
      report(0);
      // 64 KB, every value but '?', back to back in both directions
      fork
        for (int i = 0; i < 65536; i++) begin
          byte unsigned x;
          x = 8'($urandom); if (i < 256) x = 8'(i); if (x == "?") x = 8'h80;
          sent.push_back(x); send(x);
        end
        for (int i = 0; i < 65536; i++) begin
          byte unsigned y, w;
          take(y); w = sent.pop_front();
          if (y != w) $fatal(1, "echo byte %0d is %h, sent %h", i, y, w);
        end
      join
      $display("  64 KB back in order");
      // reports in the middle of traffic: no CR in the data, so CR starts a report
      reports = 0; asked = 0;
      fork
        for (int i = 0; i < 6000; i++) begin
          byte unsigned x;
          x = 8'($urandom); if (x == "?" || x == 8'h0D) x = 8'h80;
          if (i % 700 == 100) begin send("?"); asked++; end
          sent.push_back(x); send(x);
        end
        begin
          n = 0;
          while (n < 6000 || reports < 9) begin
            byte unsigned y, w;
            take(y);
            if (y == 8'h0D) begin
              take(y); if (y != 8'h0A) $fatal(1, "lone CR");
              expect_line("nano68k T1 hello, build 2701021530"); report_rest(0); reports++;
            end else begin
              w = sent.pop_front();
              if (y != w) $fatal(1, "echo byte %0d with reports is %h, sent %h", n, y, w);
              n++;
            end
          end
        end
      join
      if (reports != asked) $fatal(1, "%0d reports for %0d '?'", reports, asked);
      #(bit_in * 100) if (got.size() != 0) $fatal(1, "extra bytes");
      $display("PASS T1 echo: 64 KB and %0d bytes with %0d reports in between, nothing lost", n, reports);
    end
    $finish;
  end
endmodule
