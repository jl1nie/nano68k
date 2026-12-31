// blit.sv behind a real mem_share, with display reads and a CPU on a real l2_cache, against a pixel by pixel model of the
// framebuffer. Contract: docs/video/display138.md, acceptance 8. +seed=N +lat=N +ready=PERCENT +n=commands, or +speed
`timescale 1ns/1ps
module tb_blit;
  localparam logic [21:0] FB = 22'h3FC000;           // framebuffer, in 32-byte lines
  localparam int LINES = 16384;
  logic clk = 0; always #20 clk = ~clk;
  logic rst_n = 0, dev_reset = 0, wr = 0; logic [2:0] index = 0; logic [31:0] wdata = 0; wire [31:0] q; wire busy, done;
  wire b_valid, b_write; wire [26:5] b_addr; wire [255:0] b_wdata; wire [31:0] b_be;
  logic d_valid = 0; logic [26:5] d_addr = 0;
  wire c_valid, c_write; wire [26:5] c_addr; wire [255:0] c_wdata; wire [31:0] c_be;
  wire [2:0] s_ready, s_rvalid; wire [255:0] s_rdata, m_wdata; wire m_valid, m_write; wire [26:5] m_addr; wire [31:0] m_be;
  logic m_ready = 0, m_rvalid = 0; logic [255:0] m_rdata = 0;
  blit dut(.clk, .rst_n, .dev_reset, .wr, .index, .wdata, .q, .busy, .done, .l2_idle(!c_valid), .m_valid(b_valid), .m_ready(s_ready[2]),
    .m_write(b_write), .m_addr(b_addr), .m_wdata(b_wdata), .m_be(b_be), .m_rvalid(s_rvalid[2]), .m_rdata(s_rdata));
  mem_share share(.clk, .rst_n, .s_valid({b_valid, c_valid, d_valid}), .s_ready, .s_write({b_write, c_write, 1'b0}),
    .s_addr({b_addr, c_addr, d_addr}), .s_wdata({b_wdata, c_wdata, 256'd0}), .s_be({b_be, c_be, 32'd0}), .s_rvalid, .s_rdata,
    .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);
  logic valid = 0, write = 0, bypass = 0; logic [26:2] addr = 0; logic [31:0] data = 0; wire ready, ack; wire [31:0] rdata;
  l2_cache l2(.clk, .rst_n, .valid, .ready, .write, .burst(1'b0), .bypass, .addr, .wdata(data), .be(4'hF), .ack, .rdata,
    .m_valid(c_valid), .m_ready(s_ready[1]), .m_write(c_write), .m_addr(c_addr), .m_wdata(c_wdata), .m_be(c_be),
    .m_rvalid(s_rvalid[1]), .m_rdata(s_rdata));

  // ---- memory: the framebuffer and a few other lines; answers in order, lat clocks after the request is taken
  logic [255:0] fb[LINES], other[1024], refm[LINES], old[LINES];
  int seed, lat, ready_pct, ncmd, cycle = 0; bit stall = 0;
  logic [255:0] flying[$]; int due[$];
  always @(negedge clk) begin
    m_ready = !stall && $urandom_range(99) < ready_pct;
    m_rvalid = 0;
    if (rst_n && due.size() != 0 && due[0] <= cycle) begin m_rvalid = 1; m_rdata = flying.pop_front(); void'(due.pop_front()); end
  end
  function automatic logic [255:0] merge(logic [255:0] old, logic [255:0] d, logic [31:0] be);
    for (int i = 0; i < 32; i++) merge[8*i +: 8] = be[i] ? d[8*i +: 8] : old[8*i +: 8];
  endfunction
  always @(posedge clk) begin
    cycle++;
    if (!rst_n) begin flying.delete(); due.delete(); end
    else if (m_valid && m_ready) begin
      if (m_addr >= FB) begin
        if (m_write) fb[14'(m_addr - FB)] = merge(fb[14'(m_addr - FB)], m_wdata, m_be);
        else begin flying.push_back(fb[14'(m_addr - FB)]); due.push_back(cycle + lat); end
      end else begin
        if (m_write) other[m_addr[14:5]] = merge(other[m_addr[14:5]], m_wdata, m_be);
        else begin flying.push_back(other[m_addr[14:5]]); due.push_back(cycle + lat); end
      end
    end
  end

  // ---- the display: ten reads a scanline
  int d_left = 0, d_clock = 0; bit display_on = 1;
  always @(negedge clk) begin
    if (!rst_n) begin d_valid = 0; d_left = 0; end
    else begin
      if (d_taken) begin d_left--; d_addr = d_addr + 22'd1; end
      if (++d_clock >= 555) begin d_clock = 0; if (display_on && d_left == 0) begin d_left = 10; d_addr = FB + 22'($urandom_range(16000)); end end
      d_valid = d_left != 0;
    end
  end
  bit d_taken = 0; always @(posedge clk) d_taken = rst_n && d_valid && s_ready[0];

  // ---- the CPU on L2; on its own it works on other memory and reads the framebuffer past L2
  bit background = 0, cpu_free = 1;
  task automatic access(bit w, logic [26:2] a, logic [31:0] d, bit past);
    @(negedge clk); valid = 1; write = w; addr = a; data = d; bypass = past;
    while (!ready) @(negedge clk);
    @(negedge clk); valid = 0;
    while (!ack) @(negedge clk);
  endtask
  initial forever begin
    @(negedge clk);
    if (background && rst_n) begin
      cpu_free = 0;
      if ($urandom_range(3) == 0) access(0, {FB + 22'($urandom_range(16383)), 3'($urandom)}, 0, 1);
      else access(1'($urandom), 25'({3'($urandom), 7'd0, 6'($urandom), 3'($urandom)}), $urandom, 0);
      cpu_free = 1;
      repeat ($urandom_range(20)) @(negedge clk);
    end
  end
  task automatic quiet_cpu; background = 0; while (!cpu_free) @(negedge clk); repeat (3) @(negedge clk); while (c_valid) @(negedge clk); endtask

  // ---- rules of the BitBLT's memory port
  int out = 0, most = 0, dones = 0; bit held = 0; logic h_w; logic [26:5] h_a; logic [255:0] h_d; logic [31:0] h_be; int done_at;
  always @(posedge clk) if (!rst_n) begin out = 0; held = 0; end else begin
    if (held && (!b_valid || b_write !== h_w || b_addr !== h_a || (b_write && (b_wdata !== h_d || b_be !== h_be))))
      $fatal(1, "request withdrawn or changed, cycle %0d", cycle);
    if (b_valid) begin
      if (b_addr < FB) $fatal(1, "address %h outside the framebuffer", {b_addr, 5'd0});
      if (!busy) $fatal(1, "request while idle, cycle %0d", cycle);
      if (!b_write && out >= 4) $fatal(1, "fifth read, cycle %0d", cycle);
    end
    held = b_valid && !s_ready[2]; h_w = b_write; h_a = b_addr; h_d = b_wdata; h_be = b_be;
    if (b_valid && s_ready[2] && !b_write) out++;
    if (s_rvalid[2]) out--;
    if (out > most) most = out;
    if (done) begin dones++; done_at = cycle; end
  end

  // ---- commands and their model
  typedef struct { int op, rop, see, dx, dy, sx, sy, w, h, dbase, sbase, dp, sp, fg, bg; } cmd_t;   // bases and pitches in lines
  function automatic logic [1:0] pixel(int p); return refm[14'(p >> 7)][255 - 2*(p & 127) -: 2]; endfunction
  function automatic void model(cmd_t c);
    logic [1:0] src[$]; bit skip[$]; int i;
    src.delete(); skip.delete();
    if (c.op == 3 || c.w == 0 || c.h == 0) return;
    for (int r = 0; r < c.h; r++) for (int x = 0; x < c.w; x++) begin    // all of the source first, then the destination
      logic [1:0] v; bit s; s = 0;
      if (c.op == 0) v = 2'(c.fg);
      else if (c.op == 1) v = pixel((c.sbase*128 + (c.sy + r)*c.sp*128 + c.sx + x) & 21'h1FFFFF);
      else begin
        int a; a = (c.sbase*256 + (c.sy + r)*c.sp*256 + c.sx + x) & 22'h3FFFFF;
        v = 2'(refm[14'(a >> 8)][255 - (a & 255)] ? c.fg : c.bg);
        s = c.see != 0 && !refm[14'(a >> 8)][255 - (a & 255)];
      end
      src.push_back(v); skip.push_back(s);
    end
    i = 0;
    for (int r = 0; r < c.h; r++) for (int x = 0; x < c.w; x++) begin
      int p; logic [1:0] v, d;
      p = (c.dbase*128 + (c.dy + r)*c.dp*128 + c.dx + x) & 21'h1FFFFF;
      v = src[i]; d = pixel(p);
      if (!skip[i]) refm[14'(p >> 7)][255 - 2*(p & 127) -: 2] = c.rop == 0 ? v : c.rop == 1 ? v ^ d : c.rop == 2 ? v & d : v | d;
      i++;
    end
  endfunction

  task automatic reg_write(int i, logic [31:0] v); @(negedge clk); wr = 1; index = 3'(i); wdata = v; @(negedge clk); wr = 0; endtask
  logic [31:0] written_regs[7];
  task automatic set_up(cmd_t c);
    written_regs = '{{16'(c.dy), 16'(c.dx)}, 32'(c.dbase) << 5, {16'(c.sy), 16'(c.sx)}, 32'(c.sbase) << 5,
                     {16'(c.dp * 32), 16'(c.sp * 32)}, {16'(c.h), 16'(c.w)}, {28'd0, 2'(c.bg), 2'(c.fg)}};
    for (int i = 0; i < 7; i++) reg_write(i, written_regs[i]);
  endtask
  int started;
  task automatic start(cmd_t c); reg_write(7, {27'd0, 1'(c.see), 2'(c.rop), 2'(c.op)}); started = cycle; endtask
  task automatic finish(int d0, bit meddle);
    int t; t = cycle;
    while (dones == d0) begin
      @(negedge clk);
      if (meddle && busy && dones == d0 && $urandom_range(20) == 0) begin               // ignored while busy
        wr = 1; index = 3'($urandom); wdata = $urandom; @(negedge clk); wr = 0;
      end
      if (cycle - t > 2000000) $fatal(1, "never done");
    end
  endtask
  task automatic compare(string what);
    for (int i = 0; i < LINES; i++) if (fb[i] !== refm[i]) $fatal(1, "%s: framebuffer line %0d is %h, want %h", what, i, fb[i], refm[i]);
  endtask
  task automatic run(cmd_t c, bit meddle, string what);
    int d0; bit meddled;
    set_up(c); model(c); d0 = dones;
    start(c); finish(d0, meddle);
    @(negedge clk); compare($sformatf("%s op %0d rop %0d see %0d %0dx%0d from %0d,%0d@%0d/%0d to %0d,%0d@%0d/%0d", what, c.op, c.rop, c.see,
      c.w, c.h, c.sx, c.sy, c.sbase, c.sp, c.dx, c.dy, c.dbase, c.dp));
    if (busy) $fatal(1, "busy after done");
    repeat (3) @(negedge clk);
    if (dones != d0 + 1) $fatal(1, "done %0d times", dones - d0);
    for (int i = 0; i < 7; i++) begin
      logic [31:0] want; want = written_regs[i];
      index = 3'(i); #1;
      if (q !== want) $fatal(1, "register %0d is %h, want %h: written while busy", i, q, want);
    end
  endtask

  int directions[3][3], kinds[3], overlaps = 0;
  function automatic cmd_t some_command();
    cmd_t c; int k, over;
    c.op = $urandom_range(20) == 0 ? 3 : $urandom_range(2);
    c.rop = $urandom_range(1) != 0 ? 0 : $urandom_range(3);
    c.see = c.op == 2 ? $urandom_range(1) : 0;
    case ($urandom_range(15))
      0, 1, 2, 3, 4: c.w = 1 + $urandom_range(7);
      5, 6, 7, 8, 9, 10: c.w = 1 + $urandom_range(139);
      11, 12, 13: c.w = 100 + $urandom_range(300);
      14: c.w = 500 + $urandom_range(1200);
      default: c.w = 128 * (1 + $urandom_range(3)) - $urandom_range(2) + 1;
    endcase
    c.h = $urandom_range(12) == 0 ? 1 + $urandom_range(50) : 1 + $urandom_range(7);
    if ($urandom_range(12) == 0) c.w = 128 * (1 + $urandom_range(2)) - $urandom_range(2);   // rows that share a byte
    if ($urandom_range(30) == 0) begin if ($urandom_range(1) != 0) c.w = 0; else c.h = 0; end
    c.dp = (c.w + 127) / 128 + ($urandom_range(2) == 0 ? 0 : $urandom_range(3));
    if (c.dp == 0) c.dp = 1;
    c.dbase = $urandom_range(3) == 0 ? LINES - 1 - $urandom_range(100) : $urandom_range(LINES-1);
    c.dx = 400 + ($urandom_range(20) == 0 ? $urandom_range(3000) : $urandom_range(260));
    if ($urandom_range(5) == 0) c.dx = 512 + 128 * $urandom_range(1);
    c.dy = 8 + $urandom_range(8);
    c.fg = $urandom_range(3); c.bg = $urandom_range(3);
    over = c.op == 1 ? $urandom_range(3) : 0;
    if (over == 1 || over == 2) begin                // the same picture, in any direction
      c.sbase = c.dbase; c.sp = c.dp;
      case ($urandom_range(3))
        0: c.sx = c.dx;
        1: c.sx = c.dx + $urandom_range(8) - 4;
        2: c.sx = c.dx + $urandom_range(300) - 150;
        default: c.sx = c.dx + 128 * ($urandom_range(2) - 1);
      endcase
      c.sy = c.dy + ($urandom_range(1) != 0 ? 0 : $urandom_range(6) - 3);
    end else if (over == 3) begin                    // overlapping through the start addresses
      c.sp = c.dp; c.sbase = (c.dbase + LINES + $urandom_range(20) - 10) % LINES;
      c.sx = c.dx + $urandom_range(20) - 10; c.sy = c.dy;
    end else begin                                   // source and destination in different halves
      c.sbase = (c.dbase + LINES/2 + $urandom_range(100)) % LINES;
      c.sp = $urandom_range(10) == 0 ? 0 : (c.w + 127) / 128 + $urandom_range(5);
      c.sx = $urandom_range(700); c.sy = $urandom_range(8);
      if ($urandom_range(5) == 0) c.sx = c.dx;
    end
    return c;
  endfunction
  function automatic void count(cmd_t c);
    int ddx, ddy;
    if (c.op == 3 || c.w == 0 || c.h == 0) return;
    kinds[c.op]++;
    ddx = c.sx - c.dx; ddy = c.sy - c.dy;
    if (c.op == 1 && c.sbase == c.dbase && c.sp == c.dp && ddx < c.w && -ddx < c.w && ddy < c.h && -ddy < c.h) begin
      directions[ddy > 0 ? 2 : ddy < 0 ? 0 : 1][ddx > 0 ? 2 : ddx < 0 ? 0 : 1]++; overlaps++;
    end
  endfunction

  // ---- a command right after a CPU write that L2 still holds
  task automatic after_cpu_write;
    cmd_t c; int d0, line; logic [31:0] v;
    quiet_cpu(); display_on = 0; while (d_left != 0) @(negedge clk); repeat (lat + 5) @(negedge clk);
    c = '{op: 1, rop: 0, see: 0, dx: 0, dy: 0, sx: 0, sy: 0, w: 200, h: 3, dbase: $urandom_range(4000), sbase: 8000 + $urandom_range(4000),
          dp: 2, sp: 2, fg: 0, bg: 0};
    set_up(c);
    access(1, {FB + 22'(15000), 3'd0}, 0, 1); refm[15000][255:224] = 0;   // L2 had the port last
    repeat (3) @(negedge clk); while (c_valid) @(negedge clk);                // ack comes before the store buffer is loaded
    stall = 1; display_on = 1; d_clock = 555; repeat (3) @(negedge clk);   // the display's request waits at the port
    line = c.sbase + $urandom_range(3); v = $urandom;
    access(1, {FB + 22'(line), 3'd2}, v, 1); refm[14'(line)][255 - 64 -: 32] = v;
    model(c); d0 = dones; start(c);
    repeat (20) @(negedge clk); stall = 0;
    finish(d0, 0); @(negedge clk); compare("after a CPU write in the store buffer");
  endtask

  // ---- stopped by the RESET instruction or a restart
  task automatic stopped(bit restart);
    cmd_t c; int d0, t;
    do c = some_command(); while (c.op == 3 || c.w == 0 || c.h == 0);
    c.h = 30; c.w = 200 + $urandom_range(200); c.dp = 4 + $urandom_range(3); if (c.sp != 0) c.sp = (c.sbase + LINES + 10 - c.dbase) % LINES <= 20 ? c.dp : 4;  // overlap: equal pitches
    if (restart) quiet_cpu();
    set_up(c); for (int i = 0; i < LINES; i++) old[i] = refm[i]; model(c); d0 = dones; start(c);
    repeat ($urandom_range(restart ? 600 : 1500)) @(negedge clk);
    if ($urandom_range(1) != 0) begin stall = 1; repeat ($urandom_range(60)) @(negedge clk); end
    if (restart) begin rst_n = 0; repeat (5) @(negedge clk); rst_n = 1; stall = 0; end
    else begin dev_reset = 1; repeat (1 + $urandom_range(5)) @(negedge clk); dev_reset = 0; repeat ($urandom_range(20)) @(negedge clk); stall = 0; end
    t = cycle; while (busy) begin @(negedge clk); if (cycle - t > 1000 + 2*lat) $fatal(1, "busy after a reset"); end
    for (int i = 0; i < 7; i++) begin index = 3'(i); #1; if (q !== 0) $fatal(1, "register %0d not cleared", i); end
    if (restart) repeat (1100) @(negedge clk);      // L2 empties itself
    repeat (lat + 20) @(negedge clk);
    if (out != 0) $fatal(1, "answers left");
    for (int i = 0; i < LINES; i++) if (fb[i] !== old[i])
      for (int p = 0; p < 128; p++) if (fb[i][2*p +: 2] !== old[i][2*p +: 2] && fb[i][2*p +: 2] !== refm[i][2*p +: 2])
        $fatal(1, "after a reset line %0d holds pixels of neither picture", i);
    for (int i = 0; i < LINES; i++) refm[i] = fb[i];
  endtask

  // ---- speed at latency 16, display on, nothing else
  task automatic timed(cmd_t c, string what, int limit);
    int d0, n; set_up(c); model(c); d0 = dones; start(c); finish(d0, 0); n = done_at - started; @(negedge clk); compare(what);
    $display("speed %s: %0d clocks (limit %0d)", what, n, limit);
    if (n > limit) $fatal(1, "%s takes %0d clocks", what, n);
  endtask
  task automatic speed;
    cmd_t c;
    c = '{op: 1, rop: 0, see: 0, dx: 0, dy: 0, sx: 0, sy: 0, w: 1000, h: 600, dbase: 0, sbase: 8192, dp: 10, sp: 10, fg: 1, bg: 2};
    timed(c, "aligned copy 1000x600", 60000);
    c.dx = 1; c.sx = 1; timed(c, "aligned copy 1000x600 from x=1", 60000);
    c.dx = 0; c.sx = 1; timed(c, "copy moved 1 pixel left", 90000);
    c.dx = 1; c.sx = 0; timed(c, "copy moved 1 pixel right", 90000);
    c.sbase = 0; c.dx = 0; c.sx = 0; c.sy = 13; timed(c, "scroll up 13 lines, overlapping", 60000);
    c.sy = 0; c.op = 0; timed(c, "fill 1000x600", 30000);
    c.dx = 1; timed(c, "fill 1000x600 from x=1", 30000);
    c = '{op: 2, rop: 0, see: 0, dx: 125, dy: 3, sx: 253, sy: 0, w: 6, h: 13, dbase: 0, sbase: 12000, dp: 10, sp: 1, fg: 3, bg: 0};
    timed(c, "glyph 6x13", 1500);
    c.see = 1; timed(c, "glyph 6x13 transparent", 1500);
  endtask

  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("lat=%d", lat)) lat = 16;
    if (!$value$plusargs("ready=%d", ready_pct)) ready_pct = 70;
    if (!$value$plusargs("n=%d", ncmd)) ncmd = 3000;
    if ($test$plusargs("speed")) ready_pct = 100;
    void'($urandom(seed));
    for (int i = 0; i < LINES; i++) begin for (int j = 0; j < 8; j++) fb[i][32*j +: 32] = $urandom; refm[i] = fb[i]; end
    for (int i = 0; i < 1024; i++) other[i] = {8{$urandom}};
    repeat (5) @(negedge clk); rst_n = 1; repeat (1100) @(negedge clk);
    if ($test$plusargs("speed")) begin speed(); $display("PASS blit speed"); $finish; end
    background = 1;
    for (int i = 0; i < ncmd; i++) begin
      cmd_t c; c = some_command(); count(c);
      run(c, i % 3 == 0, "random");
      if (i % 29 == 28) begin after_cpu_write(); background = 1; end
      if (i % 43 == 42) begin stopped(0); background = 1; end
      if (i % 131 == 130) begin stopped(1); background = 1; end
    end
    for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++)
      if (ncmd >= 500 && directions[y][x] == 0) $fatal(1, "no overlap in direction %0d,%0d", x - 1, y - 1);
    if (lat >= 16 && most != 4) $fatal(1, "at most %0d reads outstanding", most);
    $display("PASS blit seed=%0d lat=%0d ready=%0d: %0d commands (%0d fill, %0d copy, %0d expand, %0d overlapping), %0d clocks",
      seed, lat, ready_pct, ncmd, kinds[0], kinds[1], kinds[2], overlaps, cycle);
    $finish;
  end
  initial begin #400ms; $fatal(1, "timeout"); end
endmodule
