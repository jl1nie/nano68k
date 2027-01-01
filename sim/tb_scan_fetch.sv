// scanout, scan_fetch and mem_share with L2 asking without pause. Contract: docs/video/display138.md, acceptance 2.
// +depth2=0|1 +lat=N (memory latency in clocks) +seed=N +blit (BitBLT asks without pause too)
`timescale 1ns/1ps
module tb_scan_fetch;
  localparam int HT = 1650, VT = 750, W = 1280, H = 720, HS0 = 1390, VS0 = 725, VS1 = 730;
  localparam logic [21:0] FB = 22'h3FC000;           // framebuffer, in 32-byte lines
  logic pix_clk = 0, clk = 0;
  always #6.734 pix_clk = ~pix_clk;                  // 74.25 MHz
  always #20 clk = ~clk;                             // 25 MHz
  logic pix_reset = 1, rst_n = 0, enable = 0, depth2;
  logic [20:0] base = 0;
  wire [31:0] palette = 32'hf0a05010;

  wire req, gnt, rvalid, underrun, base_taken, de, hsync, vsync;
  wire [20:0] addr; wire [3:0] len; wire [5:0] step; wire [127:0] rdata; wire [7:0] gray;
  scanout #(.BW(128), .COLS(64), .GROUPS(4)) scan(.turn(2'd0), .step, .pix_clk, .pix_reset, .mem_clk(clk), .mem_reset(!rst_n), .enable, .mode(1'b0), .depth2, .base, .palette,
    .underrun, .base_taken, .req, .gnt, .addr, .len, .rvalid, .rdata, .de, .hsync, .vsync, .gray);

  wire d_valid; wire [26:5] d_addr;
  logic l_valid = 0, l_write = 0, b_valid = 0, b_write = 0; logic [26:5] l_addr = 0, b_addr = 0;
  wire [2:0] s_ready, s_rvalid; wire [255:0] s_rdata, m_wdata; wire m_valid, m_write; wire [26:5] m_addr; wire [31:0] m_be;
  logic m_ready = 0, m_rvalid = 0; logic [255:0] m_rdata = 0;
  scan_fetch fetch(.clk, .rst_n, .enable, .depth2, .req, .gnt, .addr, .len, .step, .rvalid, .rdata,
    .m_valid(d_valid), .m_ready(s_ready[0]), .m_addr(d_addr), .m_rvalid(s_rvalid[0]), .m_rdata(s_rdata));
  mem_share share(.clk, .rst_n, .s_valid({b_valid, l_valid, d_valid}), .s_ready, .s_write({b_write, l_write, 1'b0}),
    .s_addr({b_addr, l_addr, d_addr}), .s_wdata('0), .s_be('0), .s_rvalid, .s_rdata,
    .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);

  function automatic logic [31:0] word_of(input logic [24:0] a);   // memory contents by long word
    word_of = (32'(a) * 32'h9e3779b1) ^ (32'(a) >> 7) ^ 32'h5a5a0f0f;
  endfunction
  function automatic logic [255:0] line_of(input logic [21:0] a);
    for (int i = 0; i < 8; i++) line_of[255 - 32*i -: 32] = word_of({a, 3'(i)});
  endfunction

  // ---- memory: takes a request a clock, answers each read lat clocks later, in order
  int seed, lat, ready_pct = 100, cycle = 0;
  bit no_answer = 0, no_accept = 0, blit = 0;
  logic [21:0] flying[$]; int due[$];
  always @(negedge clk) if (rst_n) begin
    m_ready = !no_accept && $urandom_range(99) < ready_pct;
    m_rvalid = 0;
    if (!no_answer && due.size() != 0 && due[0] <= cycle) begin
      m_rvalid = 1; m_rdata = line_of(flying.pop_front()); void'(due.pop_front());
    end
  end

  // ---- L2: a fetch and its victim again and again; BitBLT likewise
  bit l_taken = 0, l_waiting = 0, b_taken = 0, b_waiting = 0; logic [21:0] l_read, b_read;
  int l_reads = 0, l_others = 0, l_longest = 0;
  always @(negedge clk) if (rst_n) begin
    if (l_taken) l_valid = 0;
    if (b_taken) b_valid = 0;
    if (!l_valid) begin
      if (l_taken && !l_write) begin l_valid = 1; l_write = 1; l_addr = 22'($urandom_range(FB-1)); end
      else if (!l_waiting) begin l_valid = 1; l_write = 0; l_addr = 22'($urandom_range(FB-1)); l_read = l_addr; end
    end
    if (blit && !b_valid && !b_waiting) begin
      b_valid = 1; b_write = $urandom_range(1); b_addr = 22'($urandom_range(FB-1)); b_read = b_addr;
    end
  end

  // ---- checks on the memory clock
  int d_out = 0, d_reads = 0;                        // display reads outstanding; reads of this frame
  bit d_held = 0; logic [21:0] d_held_addr, line_first = FB; int line_reads = 0;
  int t_start = 0, worst[2], done_lines = 0; logic was_done = 0; bit timing = 0, calm = 1;
  always @(posedge clk) if (rst_n) begin
    cycle++;
    if (m_valid && m_ready && !m_write) begin flying.push_back(m_addr); due.push_back(cycle + lat); end
    if (s_rvalid[0]) d_out--;
    if (s_rvalid[1]) begin
      if (s_rdata !== line_of(l_read)) $fatal(1, "L2 got wrong data");
      l_waiting = 0; l_reads++;
    end
    if (s_rvalid[2]) b_waiting = 0;
    l_taken = l_valid && s_ready[1]; if (l_taken && !l_write) l_waiting = 1;
    b_taken = b_valid && s_ready[2]; if (b_taken && !b_write) b_waiting = 1;
    if (calm && l_valid && !s_ready[1] && m_valid && m_ready) l_others++;
    if (l_others > 11) $fatal(1, "L2 waits for %0d requests", l_others);
    if (l_others > l_longest) l_longest = l_others;
    if (!l_valid || s_ready[1] || !calm) l_others = 0;

    // scanout starts a picture line
    if (int'(scan.state) == 0 && scan.fresh && enable) begin line_first = FB + 22'(scan.line_base[16:3]); line_reads = 0; end
    if (d_held && (!d_valid || d_addr !== d_held_addr)) $fatal(1, "display request changed while waiting");
    if (d_valid && !d_held) begin                    // a new read: only from the picture line in hand
      d_reads++;
      if (22'(d_addr - line_first) >= (depth2 ? 10 : 5)) $fatal(1, "read of line %h outside picture line %h", d_addr, line_first);
      if (++line_reads > (depth2 ? 10 : 5)) $fatal(1, "too many reads of a picture line");
    end
    d_held = d_valid && !s_ready[0]; d_held_addr = d_addr;
    if (d_valid && s_ready[0]) d_out++;

    // time from the start of the scanline's fetch to its last word
    if (scan.done_tgl !== was_done) begin
      if (timing && calm) begin done_lines++; if (cycle - t_start > worst[depth2]) worst[depth2] = cycle - t_start; end
      timing = 0;
    end
    was_done = scan.done_tgl;
    if (scan.start) begin t_start = cycle; timing = enable; end
    if (!enable) timing = 0;
  end

  // ---- the picture
  int x = -1, y = -1; bit locked = 0, was_vs = 0;
  logic [20:0] shown = 0; bit fresh_frame = 0, tolerate = 0, is_black = 0;
  int off = 0, checked = 0, black_lines = 0, good_lines = 0, takes = 0, total_pixels = 0;
  always @(posedge clk) if (base_taken && enable) begin
    if (locked && y != VT - 1) $fatal(1, "base taken in scanline %0d", y);
    shown = base; fresh_frame = 1; takes++; d_reads = 0; checked = 0;
  end
  always @(negedge enable) fresh_frame = 0;
  always @(posedge pix_clk) off = enable ? 0 : off + 1;
  always @(negedge pix_clk) if (!pix_reset) begin
    if (locked) begin
      if (x == HT-1) begin x = 0; y = y == VT-1 ? 0 : y + 1; end else x++;
      if (de !== (x < W && y < H)) $fatal(1, "de at %0d,%0d", x, y);
      if (hsync !== (x >= HS0 && x < HS0+40)) $fatal(1, "hsync at %0d,%0d", x, y);
      if (vsync !== ((y > VS0 || (y == VS0 && x >= HS0)) && (y < VS1 || (y == VS1 && x < HS0)))) $fatal(1, "vsync at %0d,%0d", x, y);
      if (de) begin
        if (enable && fresh_frame) begin
          int n; logic [31:0] w; logic [1:0] v;
          n = x; w = word_of({FB, 3'b0} + 25'(shown) + 25'(y * (depth2 ? 80 : 40) + (depth2 ? n/16 : n/32)));
          v = depth2 ? w[31 - 2*(n%16) -: 2] : {2{w[31 - n%32]}};
          if (x == 0) is_black = tolerate && gray === 8'd0;       // a late line is black, but then all of it
          if (gray !== (is_black ? 8'd0 : palette[8*v +: 8]))
            $fatal(1, "pixel %0d,%0d is %h, want entry %0d, cycle %0d", x, y, gray, v, cycle);
          if (x == W-1) begin if (is_black) black_lines++; else good_lines++; end
          checked++; total_pixels++;
        end else if ((enable || off > 16) && gray !== 8'd0) $fatal(1, "picture while off at %0d,%0d", x, y);
      end
    end else if (vsync && !was_vs) begin locked = 1; x = HS0; y = VS0; end
    was_vs = vsync;
  end

  // ---- tests
  task automatic clocks(int n); repeat (n) @(negedge clk); endtask
  task automatic to_line(int line); while (y != line) @(posedge pix_clk); endtask
  task automatic taken; int t; t = takes; while (takes == t) @(posedge clk); @(negedge clk); endtask
  task automatic picture_end; while (y != H + 1) @(posedge pix_clk); @(negedge clk); endtask
  // The next frame, or the one whose START was just taken, must be complete and exact.
  task automatic whole_frame(bit just_taken = 0);
    if (!just_taken) taken();
    picture_end();
    if (checked != W*H) $fatal(1, "%0d pixels of a frame checked", checked);
    if (d_reads != H * (depth2 ? 10 : 5)) $fatal(1, "%0d reads in a frame", d_reads);
  endtask
  function automatic logic [20:0] some_start();      // a multiple of 128 bytes
    return 21'($urandom_range((131072 - 80*H) / 32)) * 21'd32;
  endfunction
  // Off, a new START and perhaps depth, on again.
  task automatic off_on(bit flip);
    @(negedge clk) enable = 0;
    clocks(6 + $urandom_range(20));
    base = some_start(); if (flip) depth2 = !depth2;
    clocks(6);
    enable = 1;
  endtask
  task automatic must_be_idle;
    if (req || int'(scan.state) != 0 || rvalid) $fatal(1, "scanout's request not finished after switching off");
  endtask

  int frames_black, frames_good, stale = 0, mid = 0; bit first_depth;
  initial begin
    if (!$value$plusargs("depth2=%d", first_depth)) first_depth = 1;
    if (!$value$plusargs("lat=%d", lat)) lat = 16;
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    blit = $test$plusargs("blit");
    void'($urandom(seed));
    depth2 = first_depth; base = some_start();
    clocks(10);
    @(negedge pix_clk) pix_reset = 0; @(negedge clk) rst_n = 1;
    wait (locked); clocks(2000);
    if (d_reads != 0 || d_valid) $fatal(1, "reads while off");
    enable = 1;
    whole_frame();
    if (underrun) $fatal(1, "underrun");

    // START changes in vertical blank and during the picture, also next to the moment it is taken
    for (int k = 0; k < 4; k++) begin
      fork
        whole_frame();
        begin
          for (int i = 0; i < 6; i++) begin clocks($urandom_range(60000)); base = some_start(); end
          to_line(VT - 2); to_line(VT - 1); clocks($urandom_range(5)); base = some_start();
        end
      join
    end
    if (underrun) $fatal(1, "underrun");

    // off in the middle of a fetch, and on again
    for (int k = 0; k < 6; k++) begin
      taken(); to_line(1 + $urandom_range(600));
      while (d_out == 0) @(negedge clk);
      clocks($urandom_range(k < 3 ? 3 : 200));
      mid += d_out != 0 || req || int'(scan.state) != 0;
      enable = 0; clocks(20); must_be_idle(); clocks(lat + 20);
      if (d_out != 0 || d_valid) $fatal(1, "not empty after switching off");
      off_on(k[0]);
      whole_frame();
      if (underrun) $fatal(1, "underrun after switching on");
    end
    // the same with a stopped memory: the old answers arrive after the next line has begun
    for (int k = 0; k < 6; k++) begin
      taken(); to_line(1 + $urandom_range(600)); x_blank();
      if (k < 4) no_answer = 1; else no_accept = 1;
      while (k < 4 ? d_out == 0 : !d_valid) @(negedge clk);
      clocks($urandom_range(40));
      calm = 0;
      enable = 0; clocks(30); must_be_idle();
      off_on(k[0]);
      taken(); clocks(3 + $urandom_range(30));
      stale += d_out + 32'(d_valid);
      no_answer = 0; no_accept = 0;
      whole_frame(1);
      calm = 1;                                        // the old request and a whole line may both have gone before L2
      off_on(0);                                       // clears underrun
    end
    if (stale < 6) $fatal(1, "%0d old reads left at switching on", stale);
    depth2 = first_depth;

    // memory stopped for some lines: black lines, sticky underrun, recovery
    off_on(0); taken();
    tolerate = 1; calm = 0; black_lines = 0;
    to_line(100); no_answer = 1; to_line(104); no_answer = 0;
    to_line(110);
    if (!underrun) $fatal(1, "missed underrun");
    picture_end();
    if (black_lines < 2 || black_lines > 6 || checked != W*H) $fatal(1, "%0d black lines", black_lines);
    tolerate = 0; calm = 1;
    whole_frame();
    if (!underrun) $fatal(1, "underrun not sticky");
    off_on(0);
    whole_frame();
    if (underrun) $fatal(1, "underrun not cleared");

    // memory stops at random times for random times, START moves
    tolerate = 1; calm = 0; black_lines = 0; good_lines = 0;
    for (int k = 0; k < 2; k++) begin
      taken();
      while (y == VT-1 || y < H - 20) begin
        clocks($urandom_range(3000));
        if ($urandom_range(1)) no_answer = 1; else no_accept = 1;
        clocks($urandom_range(3) == 0 ? $urandom_range(3000) : 300 + $urandom_range(600));
        no_answer = 0; no_accept = 0;
        if ($urandom_range(3) == 0) base = some_start();
      end
      picture_end();
      if (checked != W*H) $fatal(1, "%0d pixels of a late frame checked", checked);
    end
    frames_black = black_lines; frames_good = good_lines;
    if (frames_black < 20 || frames_good < 100) $fatal(1, "late lines: %0d black, %0d good", frames_black, frames_good);
    tolerate = 0; calm = 1;
    whole_frame();

    // a slower controller, for the protocol
    ready_pct = 60; off_on(0); whole_frame();
    if (underrun) $fatal(1, "underrun");
    $display("PASS scan_fetch depth2=%0d lat=%0d seed=%0d%s: %0d pixels, %0d off in a fetch, %0d old reads dropped, %0d/%0d black/good lines, %0d L2 reads, L2 waits %0d; worst fetch %0d clocks of 555 with 2 bits, %0d with 1 bit, %0d lines",
      first_depth, lat, seed, blit ? " blit" : "", total_pixels, mid, stale, frames_black, frames_good, l_reads, l_longest, worst[1], worst[0], done_lines);
    $finish;
  end
  task automatic x_blank; while (x != 20) @(posedge pix_clk); @(negedge clk); endtask
  initial begin #2s; $fatal(1, "timeout"); end
endmodule
