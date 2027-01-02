// An operating system on the whole 138K: boot ROM, card with a file system, terminal on the serial line. 25 MHz.
// +card=FILE (changed only with +keep=FILE: the card is written there at the end) +script=FILE +times=FILE +limit=MS +lat=N +beat=MS
// Script lines: "expect TEXT", "send TEXT", "sendraw HEX" (one byte), "mark NAME", "pause MS",
// "fault KIND" (the card's next chance: read = bad CRC, write = rejected, silent = no response, response = bad CRC there, late = data never comes). Every character takes its real time on the line
`timescale 1ns/1ps
module tb_m138k_os;
  parameter int RAM = 32 * 1048576, CARD = 512 * 1048576;
  logic clk = 0, rst_n = 0; always #20 clk = !clk;
  longint cyc = 0, mark = 0, limit = 0; int lat = 16; always @(posedge clk) cyc <= cyc + 1;
  logic [7:0] progress; logic stopped, panicked, uart_rx = 1, uart_tx;
  logic sd_clk, sd_cmd_o, sd_cmd_oe, c_cmd_o, c_cmd_oe; logic [3:0] sd_dat_o, sd_dat_oe, c_dat_o, c_dat_oe;
  wire cmd = sd_cmd_oe ? sd_cmd_o : c_cmd_oe ? c_cmd_o : 1'b1; wire [3:0] dat = (sd_dat_o & sd_dat_oe) | (c_dat_o & c_dat_oe) | ~(sd_dat_oe | c_dat_oe);
  logic m_reset, m_valid, m_write, m_ready = 0, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  // +display runs the pixel clock (74.25 MHz); without it the picture stands and costs nothing. +shot=FILE@MS: a frame as PGM
  logic pix_clk = 0, pix_reset = 1, de, hsync, vsync; logic [7:0] gray;
  // Without it the pixel clock runs only after reset, around a change of the display's enable (the circuit has to see
  // it) and while a portrait picture is taken.
  logic video = 0; int settle = 0;
  initial if ($test$plusargs("display")) begin fork forever #6.734 pix_clk = !pix_clk; join_none repeat (8) @(posedge pix_clk); pix_reset = 0; end
    else begin
      repeat (16) #6.734 pix_clk = !pix_clk; pix_reset = 0;
      forever begin wait (video || settle != 0); #6.734 pix_clk = !pix_clk; if (settle != 0) settle--; end
    end
  m138k_system #(.RAM_BYTES(RAM)) dut(.pix_clk, .pix_reset, .de, .hsync, .vsync, .gray, .clk, .rst_n, .keys(16'h0), .progress, .stopped, .panicked, .uart_rx, .uart_tx, .usb_clk(1'b0), .kbd_report('0), .kbd_modifiers('0), .kbd_keys('0), .mouse_report('0), .mouse_btn('0),
    .mouse_dx('0), .mouse_dy('0), .mouse_wheel('0), .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i(cmd), .sd_dat_o, .sd_dat_oe, .sd_dat_i(dat),
    .m_reset, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata, .m_be, .m_rdata);
  sd_native #(.SIZE(CARD)) card(.sclk(sd_clk), .cmd, .dat, .cmd_o(c_cmd_o), .cmd_oe(c_cmd_oe), .dat_o(c_dat_o), .dat_oe(c_dat_oe));

  // memory: a request a clock, up to 8 reads outstanding, each answered lat clocks after it was taken, in order
  logic [255:0] mem [RAM / 32]; logic [255:0] flying[$]; longint due[$];
  always @(posedge clk) begin
    m_rvalid <= 0; m_ready <= !m_reset;
    if (m_reset) begin flying.delete(); due.delete(); m_ready <= 0; end
    else begin
      if (m_valid && m_ready) begin
        if (m_addr >= RAM / 32) $fatal(1, "memory address %h", {m_addr, 5'd0});
        if (m_write) begin for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[m_addr][255 - 8*i -: 8] = m_wdata[255 - 8*i -: 8]; end
        else begin flying.push_back(mem[m_addr]); due.push_back(cyc + lat - 1); if (due.size() > 8) $fatal(1, "more than 8 reads"); end
      end
      if (due.size() != 0 && due[0] <= cyc) begin m_rvalid <= 1; m_rdata <= flying.pop_front(); void'(due.pop_front()); end
    end
  end

  // +beat=MS: state of the machine in the log, to find out where it hangs
  int beat = 0; initial void'($value$plusargs("beat=%d", beat));
  always @(posedge clk) if (beat != 0 && cyc % (beat * 25000) == 0)
    $display("%0.3f s: address %h%s, pc %h, run %b, serial idle %b, card idle %b, levels %b, card commands %0d, last %0d", now(), dut.a, dut.rw_n ? "" : " write", dut.cpu.be.wb_u.pc, dut.run, dut.s_idle, dut.d_idle, ~dut.ipl_n, card.commands, card.last_idx);

  // terminal: seen is everything printed since the last expected text
  string line = "", seen = "", file, l, what, arg; int times, script, fd, at, size, n = 0; logic over = 0, ok = 0; logic [7:0] b;
  longint errors = 0; always @(posedge clk) if (rst_n && !dut.tea_n) begin errors <= errors + 1; if (errors < 20) $display("BUS ERROR at %h, %0.3f s", dut.a, real'(cyc) / 25e6); if (errors == 5000) over = 1; end
  function automatic real now(); return real'(cyc) / 25e6; endfunction
  initial forever begin
    @(negedge uart_tx); repeat (217 + 108) @(posedge clk); for (int i = 0; i < 8; i++) begin b[i] = uart_tx; repeat (217) @(posedge clk); end
    if (!uart_tx) $fatal(1, "no stop bit"); n++;
    if (b == 8'h0A) begin if (find(line, "panic") >= 0 || find(line, "cannot mount root") >= 0) over = 1; $fwrite(times, "%0.3f %s\n", now(), line); $fflush(times); line = ""; end else if (b != 8'h0D) line = {line, string'(b)};
    seen = {seen, string'(b)}; if (seen.len() > 4000) seen = seen.substr(2000, seen.len() - 1);
  end
  function automatic int find(string h, string w);
    for (int i = 0; i + w.len() <= h.len(); i++) if (h[i] == w[0] && h.substr(i, i + w.len() - 1) == w) return i;
    return -1;
  endfunction
  task automatic key(logic [7:0] c);
    uart_rx = 0; repeat (217) @(posedge clk); for (int i = 0; i < 8; i++) begin uart_rx = c[i]; repeat (217) @(posedge clk); end uart_rx = 1; repeat (217) @(posedge clk);
  endtask

  longint first_draw = 0, last_draw = 0; int drawn = 0, was_read = 0, profile = 0;
  always @(posedge clk) if (m_valid && m_ready && !m_write && dut.c_ready && m_addr >= (RAM - 524288) / 32) was_read++;
  // +profile=FILE: during a keydraw, where the CPU is every 101 clocks (user or supervisor)
  always @(posedge clk) if (profile != 0 && cyc % 101 == 0) $fwrite(profile, "%s %h\n", dut.cpu.be.sr_r[13] ? "s" : "u", dut.cpu.be.wb_u.pc);
  always @(posedge clk) if (m_valid && m_ready && m_write && m_addr >= (RAM - 524288) / 32) begin if (first_draw == 0) first_draw <= cyc; last_draw <= cyc; drawn++; end

  // The next frame the circuit sends, as PGM. In portrait (docs/video/portrait.md) it is turned back to 720x1280.
  byte unsigned upright [0:720*1280-1];
  task automatic frame(string name);
    int f, k, x, y; logic was; logic [1:0] t;
    was = 1; forever begin @(negedge pix_clk); if (vsync && !was) break; was = vsync; end
    t = dut.video.turn; f = $fopen(name, "wb"); if (f == 0) $fatal(1, "cannot write %s", name);
    // Not one ?: of two strings: that would be a number, and written as one.
    if (t == 1 || t == 2) $fwrite(f, "P5\n720 1280\n255\n"); else $fwrite(f, "P5\n1280 720\n255\n");
    k = 0; while (k < 1280 * 720) begin
      @(negedge pix_clk);
      if (de) begin
        x = k % 1280; y = k / 1280; k++;
        if (t == 1) upright[x * 720 + 719 - y] = gray; else if (t == 2) upright[(1279 - x) * 720 + y] = gray; else $fwrite(f, "%c", gray);
      end
    end
    if (t == 1 || t == 2) for (int i = 0; i < 720 * 1280; i++) $fwrite(f, "%c", upright[i]);
    $fclose(f);
  endtask
  always @(dut.video.enable) settle = 1000;

  // the script's "shot FILE": what the display's registers show, taken from memory, so without the pixel clock.
  // In portrait it is taken from the circuit's output instead, two frames later.
  task automatic picture(string name);
    int f, n; logic was; logic [18:0] b; logic [7:0] d; logic [1:0] v; logic [31:0] pal;
    if (dut.video.on && (dut.video.turn == 1 || dut.video.turn == 2)) begin
      video = 1; was = 1; n = 0;
      while (n < 2) begin @(negedge pix_clk); if (vsync && !was) n++; was = vsync; end
      frame(name); video = 0;
      if (dut.video.underrun) $fatal(1, "display underrun");
      $fwrite(times, "@@ shot %s: %0.3f s\n", name, now()); $fflush(times); return;
    end
    f = $fopen(name, "wb"); if (f == 0) $fatal(1, "cannot write %s", name); $fwrite(f, "P5\n1280 720\n255\n"); pal = dut.video.palette;
    for (int k = 0; k < 1280 * 720; k++) begin
      b = 19'({dut.video.start, 7'd0} + 19'(dut.video.two ? k / 4 : k / 8)); d = mem[(RAM - 524288 + int'(b)) / 32][255 - 8 * b[4:0] -: 8];
      v = dut.video.two ? d[7 - 2 * (k % 4) -: 2] : {2{d[7 - k % 8]}}; $fwrite(f, "%c", dut.video.on ? pal[8 * v +: 8] : 8'd0);
    end
    $fclose(f); $fwrite(times, "@@ shot %s: %0.3f s\n", name, now()); $fflush(times);
  endtask

  string shot; int shot_ms = -1;
  initial if ($value$plusargs("shot=%s", shot)) begin
    int at;
    at = shot.len() - 1; while (at > 0 && shot[at] != "@") at--;
    if (at == 0 || !$test$plusargs("display")) $fatal(1, "+shot=FILE@MS needs +display");
    shot_ms = shot.substr(at + 1, shot.len() - 1).atoi(); shot = shot.substr(0, at - 1);
    while (cyc < longint'(shot_ms) * 25000) @(posedge clk);
    frame(shot);
    shot_ms = -1; $display("shot written: %s, %0.3f s", shot, real'(cyc) / 25e6);
  end

  initial begin
    if (!$value$plusargs("card=%s", file)) $fatal(1, "no card"); fd = $fopen(file, "rb"); if (fd == 0) $fatal(1, "cannot open %s", file);
    at = $fread(card.words, fd); $fclose(fd); if (at % 524288 != 0) $fatal(1, "card of %0d bytes: too large or no multiple of 512 KiB", at); size = at; card.csize = size / 524288 - 1; card.strict = 1;
    for (int i = 0; i < 64; i++) card.rep[i] = 0; {card.rep[0], card.rep[1], card.rep[2]} = 24'h023580;                 // SCR: version 2, 1 and 4 lines
    if (!$value$plusargs("times=%s", file)) file = "/dev/null"; times = $fopen(file, "w"); void'($value$plusargs("lat=%d", lat)); void'($value$plusargs("limit=%d", limit));
    for (int i = 0; i < RAM / 32; i++) mem[i] = {8{32'hDEADBEEF ^ 32'(i * 32'h9E3779B1)}};
    repeat (10) @(posedge clk); rst_n = 1;
    if (!$value$plusargs("script=%s", file)) $fatal(1, "no script"); script = $fopen(file, "r");
    while (!over && $fgets(l, script) != 0) begin
      l = l.substr(0, l.len() - 2); at = find(l, " "); what = at < 0 ? l : l.substr(0, at - 1); arg = at < 0 || at + 1 >= l.len() ? "" : l.substr(at + 1, l.len() - 1);
      if (what == "expect") begin
        at = -1; while (!over && at < 0) begin repeat (500) @(posedge clk); at = find(seen, arg); over = over || panicked || stopped || (limit != 0 && cyc > limit * 25000); end
        if (at >= 0) begin at += arg.len(); seen = at >= seen.len() ? "" : seen.substr(at, seen.len() - 1); end
      end else if (what == "send") begin repeat (25000) @(posedge clk); foreach (arg[i]) key(arg[i]); key(8'h0D); end
      else if (what == "shot") picture(arg);
      else if (what == "keydraw") begin                // send a key; when is the framebuffer written, until 200 ms without a write?
        longint k0; repeat (25000) @(posedge clk); key(8'(arg.atohex())); k0 = cyc; drawn = 0; was_read = 0; if ($value$plusargs("profile=%s", file)) profile = $fopen({file, ".", arg}, "w"); first_draw = 0; last_draw = k0;
        while (!over && cyc < last_draw + 5000000) begin repeat (100) @(posedge clk); over = limit != 0 && cyc > limit * 25000; end
        $fwrite(times, "@@ key %s: first pixel %0.1f ms, last %0.1f ms, %0d writes, %0d reads\n", arg, real'(first_draw - k0) / 25000, real'(last_draw - k0) / 25000, drawn, was_read); $fflush(times);
        if (profile != 0) begin $fclose(profile); profile = 0; end
      end
      else if (what == "sendraw") begin repeat (25000) @(posedge clk); key(8'(arg.atohex())); end
      else if (what == "pause") repeat (arg.atoi() * 25000) @(posedge clk);
      else if (what == "fault") begin
        card.at = 0; case (arg)
          "read": begin card.f_times = 1; card.f_bit = 77; card.f_dcrc = 1; end
          "write": card.f_stat = 3'b101;
          "silent": card.f_silent = 1;
          "response": card.f_rcrc = 20;
          "late": card.f_dsilent = 1;
          default: $fatal(1, "fault %s", arg);
        endcase
        while (!over && (card.f_dcrc || card.f_stat != 3'b010 || card.f_silent != 0 || card.f_rcrc != 0 || card.f_dsilent)) begin repeat (500) @(posedge clk); over = limit != 0 && cyc > limit * 25000; end
        $fwrite(times, "@@ fault %s: %0.3f s\n", arg, now()); $fflush(times);
      end
      else if (what == "mark") begin $fwrite(times, "@@ %s: %0.3f s, +%0d clocks\n", arg, now(), cyc - mark); $fflush(times); mark = cyc; end
    end
    while (shot_ms >= 0) @(posedge clk);
    ok = !over; $fwrite(times, "%0.3f %s\n", now(), line); $fclose(times);
    if ($value$plusargs("keep=%s", file)) begin fd = $fopen(file, "wb"); for (int i = 0; i < size / 4; i++) $fwrite(fd, "%u", {<<8{card.words[i]}}); $fclose(fd); end
    $display("%s %0.2f simulated seconds, %0d characters, %0d card commands, %0d bus errors, progress %h%s%s", ok ? "PASS" : "FAIL", now(), n, card.commands, errors, progress, stopped ? ", stopped" : "", panicked ? ", panicked" : "");
    $finish;
  end
endmodule
