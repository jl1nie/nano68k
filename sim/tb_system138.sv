// T4 (boards/console138k/system) at its pins, with the CPU, the boot ROM and a card model. Contract:
// docs/system/console138k.md, Test circuits. The PLLs and serialisers are those of console138k_prims.sv; Gowin_PLL and
// the DDR3 controller (its user side only) are below. +test=run|late|nocpu|nomem|novideo, the last three with
// +deadpll=16, +nomempll and +deadpll=14.
`timescale 1ns/1fs
module tb_system138;
  localparam int SECOND = 250_000;                 // clocks of 20 ns: a second of the design lasts 5 ms
  localparam int DEBOUNCE = 5000, CALIB_WAIT = 64; // 100 us
  localparam real MS = 1.0e6, BIT = 1.0e9 / 115200;
  localparam string BANNER = "\r\nnano68k 138K boot 1\r\n", END = "no boot image\r\n", NOCARD = "no card\r\n";

  logic clk = 0;
  always #10 clk = !clk;
  logic key_n = 1, uart_rx = 1;
  wire uart_tx, led, hdmi_5v, tmds_clk_p, tmds_clk_n, sd_clk;
  wire [2:0] tmds_d_p, tmds_d_n;
  tri1 sd_cmd; tri1 [3:0] sd_dat;
  wire [14:0] ddr_addr; wire [2:0] ddr_bank; wire [3:0] ddr_dm;
  wire ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n;
  wire [31:0] ddr_dq; wire [3:0] ddr_dqs, ddr_dqs_n;
  system #(.SECOND(SECOND), .DEBOUNCE(DEBOUNCE), .CALIB_WAIT(CALIB_WAIT)) dut(.*);

  // ---- card: sectors of zeros, so the ROM ends with "no boot image"
  wire c_cmd_o, c_cmd_oe; wire [3:0] c_dat_o, c_dat_oe;
  assign sd_cmd = c_cmd_oe ? c_cmd_o : 1'bz;
  for (genvar i = 0; i < 4; i++) begin : g_dat
    assign sd_dat[i] = c_dat_oe[i] ? c_dat_o[i] : 1'bz;
  end
  sd_native #(.SIZE(8192)) card(.sclk(sd_clk), .cmd(sd_cmd), .dat(sd_dat), .cmd_o(c_cmd_o), .cmd_oe(c_cmd_oe), .dat_o(c_dat_o), .dat_oe(c_dat_oe));
  // what the card drives is what is on the pin: the FPGA has let go
  always @(posedge sd_clk) begin
    if (c_cmd_oe && sd_cmd !== c_cmd_o) $fatal(1, "sd_cmd is driven against the card");
    if ((sd_dat & c_dat_oe) !== (c_dat_o & c_dat_oe)) $fatal(1, "sd_dat is driven against the card");
  end

  // ---- the serial line: every character from either sender, with a stop bit
  string text = "";
  realtime start_bit = 0;
  int chars = 0;
  initial forever begin
    logic [7:0] b;
    @(negedge uart_tx);
    start_bit = $realtime;
    #(BIT / 2); if (uart_tx !== 0) $fatal(1, "start bit");
    for (int i = 0; i < 8; i++) begin #(BIT); b[i] = uart_tx; end
    #(BIT); if (uart_tx !== 1) $fatal(1, "stop bit");
    text = {text, string'(b)}; chars++;
  end
  function automatic string printable(string s);
    string r = "";
    for (int i = 0; i < s.len(); i++)
      r = {r, s[i] == 8'h0D ? "" : s[i] == 8'h0A ? "|" : s[i] < 32 || s[i] > 126 ? "." : s.substr(i, i)};
    return r;
  endfunction
  // the line must have said exactly `want`; waits for its length
  task automatic says(string want, real limit);
    realtime end_ = $realtime + limit;
    while (text.len() < want.len()) begin
      #10000; if ($realtime > end_) $fatal(1, "after %0.1f ms the line says '%s', want '%s'", $realtime / MS, printable(text), printable(want));
    end
    if (text != want) $fatal(1, "the line says '%s', want '%s'", printable(text), printable(want));
  endtask

  // ---- LED, video clock and SD clock, seen at the pins
  int blinks = 0, lit = 0, tmds_edges = 0, sd_edges = 0;
  always @(led) blinks++;
  always @(posedge led) lit++;
  always @(tmds_clk_p) tmds_edges++;
  always @(posedge sd_clk) sd_edges++;
  task automatic picture(bit there);
    int was = tmds_edges;
    #(0.02 * MS);
    if (!hdmi_5v) $fatal(1, "K14 is low");
    if (there && tmds_edges - was < 1000) $fatal(1, "no HDMI clock");
    if (!there && tmds_edges - was != 0) $fatal(1, "HDMI clock without a video PLL");
  endtask
  task automatic blinking;
    int was = blinks;
    #(12 * MS);                                    // 2.4 s of the design: a change every half second
    if (blinks - was < 4 || blinks - was > 5) $fatal(1, "LED changed %0d times in 2.4 s", blinks - was);
  endtask

  initial begin #(400 * MS); $fatal(1, "no end: %s", printable(text)); end

  string test, want;
  initial begin
    void'($value$plusargs("test=%s", test));
    case (test)
      "run", "novideo": begin
        says(BANNER, 9 * MS);                      // before the printer's 2 s: nothing else on the line
        picture(test == "run");
        says({BANNER, END}, 100 * MS);
        if (card.commands < 8 || !card.wide) $fatal(1, "%0d commands to the card, wide %0d", card.commands, card.wide);
        if (test == "novideo") begin
          picture(0);
          $display("PASS system novideo: boot to '%s' with the video PLL dead, no HDMI clock", "no boot image");
          $finish;
        end
        dut.pll_video.pll.off = 1;                 // the picture has been seen: the rest of the run without it
        blinking;
        text = "";
        card.f_dead = 1;                           // from here the socket is empty: the restarts end sooner
        // a bounce shorter than the 10 ms is not a press
        key_n = 0; #(DEBOUNCE * 10.0); key_n = 1;
        #(1 * MS); if (text != "") $fatal(1, "a bounce of the key restarted the system: %s", printable(text));
        // a press restarts the computer, not the memory controller
        key_n = 0; #(1 * MS); key_n = 1;
        says({BANNER, NOCARD}, 100 * MS);
        // held for longer than 2 s, it is named as the reason
        text = ""; key_n = 0;
        says("waiting: key\r\nwaiting: key\r\n", 30 * MS);
        if (text.len() != 28) $fatal(1, "printer");
        #(1 * MS); key_n = 1; text = "";
        says({BANNER, NOCARD}, 100 * MS);
        if (dut.u_ddr3.resets != 0) $fatal(1, "the key reset the DDR3 controller");
        // calibration lost: LED steady on, nothing reset, nothing printed
        text = ""; dut.u_ddr3.lose = 1;
        #(1 * MS);
        begin
          int was = blinks;
          #(15 * MS);
          if (!led || blinks != was) $fatal(1, "LED does not stay on after a lost calibration");
        end
        if (text != "") $fatal(1, "a lost calibration printed '%s'", printable(text));
        if (dut.u_ddr3.resets != 0) $fatal(1, "a lost calibration reset the controller");
        $display("PASS system run: boot through the bridge to 'no boot image', %0d SD commands on 4 lines, HDMI clock, LED, key, lost calibration", card.commands);
      end
      "late": begin
        dut.u_ddr3.hold = 1; key_n = 0;
        says("waiting: calibration key\r\n", 14 * MS);
        if ($realtime < 10 * MS) $fatal(1, "the first reason after %0.2f ms, want 2 s", $realtime / MS);
        key_n = 1;
        want = "waiting: calibration key\r\nwaiting: calibration\r\n";
        says(want, 7 * MS);
        begin                                      // calibration arrives in the middle of the third character of the next
          int first = chars;
          while (chars < first + 2) #1000;
          @(negedge uart_tx); #(4.5 * BIT);
        end
        if (lit != 0) $fatal(1, "LED lit before calibration");
        dut.u_ddr3.hold = 0;
        says({want, "wai", BANNER}, 10 * MS);
        blinking;
        $display("PASS system late: reasons after 2 s and once a second, line handed over between two characters, clean start");
      end
      "nocpu", "nomem": begin
        want = test == "nocpu" ? "waiting: cpu-pll calibration\r\n" : "waiting: memory-pll calibration\r\n";
        #(9.9 * MS); if (chars != 0) $fatal(1, "a reason before 2 s");
        says(want, 4 * MS);
        says({want, want}, 6 * MS);
        if ($realtime < 15 * MS || $realtime > 19 * MS) $fatal(1, "the second reason at %0.2f ms", $realtime / MS);
        says({want, want, want}, 6 * MS);
        picture(1);
        if (lit != 0) $fatal(1, "LED lit");
        if (sd_edges != 0 || sd_cmd !== 1 || sd_dat !== 4'hF) $fatal(1, "SD pins are active in reset");
        $display("PASS system %s: '%s' once a second from 2 s, LED off, SD lines released", test, want.substr(0, want.len() - 3));
      end
      default: $fatal(1, "+test");
    endcase
    $finish;
  end
endmodule

// The controller's PLL: only its lock is modelled, as nothing here uses the memory clock. +nomempll: never.
module Gowin_PLL(output reg lock, output clkout0, clkout1, clkout2, input clkin, init_clk, reset, enclk0, enclk1, enclk2);
  initial begin lock = 0; if (!$test$plusargs("nomempll")) #3000 lock = 1; end
  assign clkout0 = 0, clkout1 = 0, clkout2 = 0;
endmodule

// The user side of Gowin's DDR3 controller at 100 MHz: 128 MiB, random ready signals, reads answered in order after 29
// clocks. The bench sets hold (no calibration yet) and lose. The rules are checked as in tb_ddr3.sv, shorter.
module DDR3_Memory_Interface_Top (
  input clk, rst_n, memory_clk, pll_lock, burst, sr_req, ref_req, cmd_en, wr_data_en, wr_data_end,
  input [2:0] cmd, input [28:0] addr, input [255:0] wr_data, input [31:0] wr_data_mask,
  output reg pll_stop, clk_out, init_calib_complete, cmd_ready, wr_data_rdy, rd_data_valid,
  output reg [255:0] rd_data,
  output ddr_rst, rd_data_end, sr_ack, ref_ack,
  output [14:0] O_ddr_addr, output [2:0] O_ddr_ba, output [3:0] O_ddr_dqm,
  output O_ddr_cs_n, O_ddr_ras_n, O_ddr_cas_n, O_ddr_we_n, O_ddr_clk, O_ddr_clk_n, O_ddr_cke, O_ddr_odt, O_ddr_reset_n,
  inout [31:0] IO_ddr_dq, inout [3:0] IO_ddr_dqs, IO_ddr_dqs_n
);
  bit hold = 0, lose = 0, up = 0;
  int resets = 0, count = 0;
  longint cyc = 0, due [$];
  logic [255:0] memory [int], flying [$];
  assign ddr_rst = 0, rd_data_end = rd_data_valid, sr_ack = 0, ref_ack = 0;
  assign {O_ddr_addr, O_ddr_ba, O_ddr_dqm} = '0;
  assign {O_ddr_cs_n, O_ddr_ras_n, O_ddr_cas_n, O_ddr_we_n, O_ddr_clk, O_ddr_clk_n, O_ddr_cke, O_ddr_odt, O_ddr_reset_n} = '0;
  initial begin pll_stop = 0; clk_out = 0; init_calib_complete = 0; cmd_ready = 0; wr_data_rdy = 0; rd_data_valid = 0; end
  initial begin #1.7; forever #5 clk_out = !clk_out && pll_lock; end
  always @(negedge rst_n) if (up) resets++;
  always @(negedge clk_out) begin
    cyc++;
    if (!rst_n) count = 0; else if (!hold && count < 20) count++;
    init_calib_complete = rst_n && count == 20 && !lose;
    if (init_calib_complete) up = 1;
    cmd_ready = init_calib_complete && $urandom_range(3) != 0;
    wr_data_rdy = init_calib_complete && $urandom_range(2) != 0;
    rd_data_valid = 0;
    if (due.size() != 0 && due[0] <= cyc) begin rd_data_valid = 1; rd_data = flying.pop_front(); void'(due.pop_front()); end
  end
  always @(posedge clk_out) if (cmd_en) begin
    logic [255:0] v; int a;
    if (!up) $fatal(1, "command before calibration");
    if (!cmd_ready || (cmd == 0 && !wr_data_rdy) || (cmd == 0) != wr_data_en || wr_data_end != wr_data_en) $fatal(1, "command out of turn");
    a = int'(addr);
    v = memory.exists(a) ? memory[a] : 256'd0;
    if (cmd == 0) begin
      for (int i = 0; i < 32; i++) if (!wr_data_mask[i]) v[8*i +: 8] = wr_data[8*i +: 8];
      memory[a] = v;
    end else begin
      flying.push_back(v); due.push_back(cyc + 29);
      if (due.size() > 8) $fatal(1, "ninth read at the controller");
    end
  end
endmodule
