// The 138K's portrait picture: scanout, scan_fetch and mem_share with L2 asking without pause.
// Contract: docs/video/portrait.md, acceptance 3. +turn=1|2 +depth2=0|1 +lat=N +seed=N +blit (BitBLT asks without pause too)
`timescale 1ns/1ps
module tb_portrait_mem;
  localparam int HT = 1650, VT = 750, W = 1280, H = 720, HS0 = 1390, VS0 = 725, VS1 = 730;
  localparam logic [21:0] FB = 22'h3FC000;           // framebuffer, in 32-byte lines
  logic pix_clk = 0, clk = 0;
  always #6.734 pix_clk = ~pix_clk;                  // 74.25 MHz
  always #20 clk = ~clk;                             // 25 MHz
  logic pix_reset = 1, rst_n = 0, enable = 0, depth2;
  logic [1:0] turn;
  logic [20:0] base = 0;
  wire [31:0] palette = 32'hf0a05010;

  wire req, gnt, rvalid, underrun, base_taken, de, hsync, vsync;
  wire [20:0] addr; wire [3:0] len; wire [5:0] step; wire [127:0] rdata; wire [7:0] gray;
  scanout #(.BW(128), .COLS(64), .GROUPS(4)) scan(.pix_clk, .pix_reset, .mem_clk(clk), .mem_reset(!rst_n), .enable, .mode(1'b0),
    .depth2, .turn, .base, .palette, .underrun, .base_taken, .req, .gnt, .addr, .len, .step, .rvalid, .rdata, .de, .hsync,
    .vsync, .gray);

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
  int seed, lat, cycle = 0;
  bit no_answer = 0, no_accept = 0, blit = 0;
  logic [21:0] flying[$]; int due[$];
  always @(negedge clk) if (rst_n) begin
    m_ready = !no_accept;
    m_rvalid = 0;
    if (!no_answer && due.size() != 0 && due[0] <= cycle) begin
      m_rvalid = 1; m_rdata = line_of(flying.pop_front()); void'(due.pop_front());
    end
  end

  // ---- L2: a fetch and its victim again and again; BitBLT likewise
  bit l_taken = 0, l_waiting = 0, b_taken = 0, b_waiting = 0; logic [21:0] l_read;
  int l_reads = 0, l_others = 0, l_longest = 0;
  always @(negedge clk) if (rst_n) begin
    if (l_taken) l_valid = 0;
    if (b_taken) b_valid = 0;
    if (!l_valid) begin
      if (l_taken && !l_write) begin l_valid = 1; l_write = 1; l_addr = 22'($urandom_range(FB-1)); end
      else if (!l_waiting) begin l_valid = 1; l_write = 0; l_addr = 22'($urandom_range(FB-1)); l_read = l_addr; end
    end
    if (blit && !b_valid && !b_waiting) begin
      b_valid = 1; b_write = 1'($urandom); b_addr = 22'($urandom_range(FB-1));
    end
  end

  // ---- checks on the memory clock
  int d_out = 0, d_reads = 0, frames_counted = 0; bit d_held = 0, clean = 0, calm = 1; logic [21:0] d_held_addr;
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
    // L2 waits for at most one group of eight reads and one BitBLT request
    if (calm && turn != 0 && l_valid && !s_ready[1] && m_valid && m_ready) l_others++;
    if (l_others > 9) $fatal(1, "L2 waits for %0d requests", l_others);
    if (l_others > l_longest) l_longest = l_others;
    if (!l_valid || s_ready[1] || !calm) l_others = 0;
    // One read for each picture line of each strip
    if (base_taken && enable) begin
      if (clean && turn != 0) begin
        if (d_reads != 12 * 1280) $fatal(1, "%0d reads for a frame", d_reads);
        frames_counted++;
      end
      d_reads = 0; clean = calm;
    end
    if (!enable || !calm) clean = 0;
    if (d_held && (!d_valid || d_addr !== d_held_addr)) $fatal(1, "display request changed while waiting");
    if (d_valid && !d_held) begin
      d_reads++;
      if (d_addr < FB) $fatal(1, "read outside the framebuffer at %h", d_addr);
    end
    d_held = d_valid && !s_ready[0]; d_held_addr = d_addr;
    if (d_valid && s_ready[0]) d_out++;
    if (d_out > 8) $fatal(1, "%0d reads outstanding", d_out);
  end

  // ---- the picture: pixel (u,v) appears where the contract says
  int x = -1, y = -1; bit locked = 0, was_vs = 0;
  logic [20:0] taken_base = 0, shown = 0; bit taken = 0, check = 0, tolerate = 0, is_black = 0;
  int off = 0, checked = 0, black_strips = 0, total = 0, frames = 0, strip = -1;
  always @(posedge clk) if (base_taken && enable) begin taken_base = base; taken = 1; end
  always @(negedge enable) begin taken = 0; check = 0; end
  always @(posedge pix_clk) off = enable ? 0 : off + 1;
  always @(negedge pix_clk) if (!pix_reset) begin
    if (locked) begin
      if (x == HT-1) begin
        x = 0; y = y == VT-1 ? 0 : y + 1;
        if (y == 0) begin check = taken && enable; shown = taken_base; checked = 0; frames++; end
      end else x++;
      if (de !== (x < W && y < H)) $fatal(1, "de at %0d,%0d", x, y);
      if (hsync !== (x >= HS0 && x < HS0+40)) $fatal(1, "hsync at %0d,%0d", x, y);
      if (vsync !== ((y > VS0 || (y == VS0 && x >= HS0)) && (y < VS1 || (y == VS1 && x < HS0)))) $fatal(1, "vsync at %0d,%0d", x, y);
      if (de) begin
        if (enable && check) begin
          int u, v, s, pitch; logic [31:0] w; logic [1:0] p;
          if (turn == 1) begin v = x; u = 719 - y; pitch = depth2 ? 48 : 24; end
          else if (turn == 2) begin v = 1279 - x; u = y; pitch = depth2 ? 48 : 24; end
          else begin u = x; v = y; pitch = depth2 ? 80 : 40; end
          w = word_of({FB, 3'b0} + 25'(17'(32'(shown) + v * pitch + (depth2 ? u/16 : u/32))));
          p = depth2 ? w[31 - 2*(u%16) -: 2] : {2{w[31 - u%32]}};
          s = turn == 0 ? y : (turn == 1 ? 719 - y : y) / 64;   // a late line or strip is black, but all of it
          if (x == 0 && (y == 0 || s != strip)) begin strip = s; is_black = tolerate && gray === 8'd0; black_strips += is_black; end
          if (gray !== (is_black ? 8'd0 : palette[8*p +: 8]))
            $fatal(1, "pixel %0d,%0d is %h, want entry %0d, turn %0d, cycle %0d", x, y, gray, p, turn, cycle);
          checked++; total++;
        end else if ((enable || off > 16) && gray !== 8'd0) $fatal(1, "picture while off at %0d,%0d", x, y);
      end
    end else if (vsync && !was_vs) begin locked = 1; x = HS0; y = VS0; end
    was_vs = vsync;
  end

  // ---- how long before its first scanline each strip was complete
  realtime done_at[$]; real margin = 1.0e9; logic was_done = 0;
  always @(posedge clk) begin
    if (scan.turned.done_tgl !== was_done && enable) done_at.push_back($realtime);
    was_done = scan.turned.done_tgl;
  end
  always @(posedge pix_clk) if (scan.turned.first_line && done_at.size() != 0) begin
    real m; m = ($realtime - done_at.pop_front()) / (1650 * 13.468);
    if (calm && m < margin) margin = m;
  end

  // ---- tests
  task automatic clocks(int n); repeat (n) @(negedge clk); endtask
  task automatic to_line(int line); while (y == line) @(posedge pix_clk); while (y != line) @(posedge pix_clk); endtask
  // The next picture that starts from here on, which must be complete and exact. Right after enable there may
  // have been no time for its first strip: then that picture is black and the one after it counts.
  task automatic picture_start; to_line(0); while (x != 10) @(posedge pix_clk); endtask
  task automatic whole_frame;
    picture_start();
    if (!check) picture_start();
    if (!check) $fatal(1, "no picture");
    to_line(H + 1);
    if (checked != W*H) $fatal(1, "%0d pixels of a frame checked", checked);
  endtask
  // The frame after the next is right, whatever happened before.
  task automatic recovered;
    tolerate = 1; to_line(0); to_line(H + 1); tolerate = 0; calm = 1; done_at.delete(); whole_frame();
  endtask
  // Start addresses: any multiple of 128 bytes, also with the picture running over the end. Landscape benches keep inside.
  function automatic logic [20:0] some_start(); some_start = 21'($urandom_range(131072/32 - 1 - (turn == 0 ? 1800 : 0))) * 21'd32; endfunction
  task automatic off_on(logic [1:0] to, bit flip);
    @(negedge clk) enable = 0;
    clocks(6 + $urandom_range(20));
    turn = to; base = some_start(); if (flip) depth2 = !depth2;
    clocks(6);
    done_at.delete(); enable = 1;
  endtask

  int mid = 0, stale = 0; logic [1:0] first; bit first_depth;
  initial begin
    if (!$value$plusargs("turn=%d", first)) first = 1;
    if (!$value$plusargs("depth2=%d", first_depth)) first_depth = 1;
    if (!$value$plusargs("lat=%d", lat)) lat = 16;
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    blit = $test$plusargs("blit");
    void'($urandom(seed));
    turn = first; depth2 = first_depth; base = some_start();
    clocks(10);
    @(negedge pix_clk) pix_reset = 0; @(negedge clk) rst_n = 1;
    wait (locked); clocks(2000);
    if (d_out != 0 || d_valid) $fatal(1, "reads while off");
    enable = 1;
    whole_frame(); whole_frame();
    // START changes at any time, also right after it was taken
    fork
      begin whole_frame(); whole_frame(); end
      begin
        repeat (2) begin @(posedge clk); while (!base_taken) @(posedge clk); #1 base = some_start(); end
        repeat (6) begin clocks($urandom_range(60000)); base = some_start(); end
      end
    join
    if (underrun) $fatal(1, "underrun");
    if (frames_counted < 3) $fatal(1, "reads of %0d frames counted", frames_counted);

    // off in the middle of a fetch, and on again
    for (int k = 0; k < 2; k++) begin
      to_line(1 + $urandom_range(600));
      while (d_out == 0) @(negedge clk);
      clocks($urandom_range(3));
      mid++;
      enable = 0; clocks(lat + 40);
      if (req || d_out != 0 || d_valid) $fatal(1, "not empty after switching off");
      off_on(first, k[0]);
      whole_frame();
      if (underrun) $fatal(1, "underrun after switching on");
    end
    // stopped memory: old answers arrive after the switch to the other direction, to landscape and back
    for (int k = 0; k < 4; k++) begin
      logic [1:0] to; to = k == 0 ? 2'(3 - first) : k == 1 ? 2'd0 : k == 2 ? first : 2'd0;
      to_line(1 + $urandom_range(600));
      calm = 0;
      if (k < 2) no_answer = 1; else no_accept = 1;
      while (k < 2 ? d_out == 0 : !d_valid) @(negedge clk);
      enable = 0; clocks(30);
      off_on(to, k[0]);
      // Old answers still on their way when the new session asks for its first words must not be taken for them.
      if (k < 2) begin while (!d_valid) @(negedge clk); clocks(20); end
      else clocks(300 + $urandom_range(3000));
      stale += d_out + 32'(d_valid);
      no_answer = 0; no_accept = 0;
      recovered();
      off_on(to, 0); whole_frame();                  // clears underrun
      if (underrun) $fatal(1, "underrun after a change of direction");
      off_on(first, 0); whole_frame();
    end
    if (stale == 0) $fatal(1, "no old reads left at switching on");

    // memory stopped: black strips, sticky underrun, right again in the frame after the next
    for (int k = 0; k < 3; k++) begin
      int had;
      had = black_strips;
      to_line(k == 0 ? 100 : k == 1 ? 690 : 722);
      calm = 0; tolerate = 1;
      if (k == 1) no_accept = 1; else no_answer = 1;
      to_line(k == 0 ? 300 : k == 1 ? 20 : 749);
      no_answer = 0; no_accept = 0;
      recovered();
      if (k == 0 && (!underrun || black_strips == had)) $fatal(1, "missed underrun");
    end
    if (!underrun) $fatal(1, "underrun not sticky");
    off_on(first, 0); whole_frame();
    if (underrun) $fatal(1, "underrun not cleared");
    $display("PASS portrait memory turn=%0d depth2=%0d lat=%0d seed=%0d%s: %0d pixels, %0d off in a fetch, %0d old reads, %0d black strips, %0d L2 reads, L2 waits %0d, strips ready at least %0.2f lines early",
      first, first_depth, lat, seed, blit ? " blit" : "", total, mid, stale, black_strips, l_reads, l_longest, margin);
    $finish;
  end
  initial begin #2s; $fatal(1, "timeout"); end
endmodule
