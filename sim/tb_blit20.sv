// The Nano's BitBLT in the whole memory system: nano_system with its real cache, controller and scanout, the SDRAM model, and
// in place of the CPU core a bus master that works all the time in other memory and, between commands, on the framebuffer.
// The expected picture is computed pixel by pixel. Contract: docs/video/blit20.md, acceptance 1 to 3.
// +seed=N +n=commands (0: only the directed tests) or +speed
`timescale 1ns/1ps

// Stands for the CPU core: the same pins, driven by the tasks of the bench.
module TG68KdotC_Kernel(
  input logic clk, nReset, clkena_in, input logic [15:0] data_in, input logic [2:0] IPL, input logic IPL_autovector, berr,
  output logic halted, nResetOut, input logic [1:0] CPU, input logic CPU030, EC030, s21_en, long_ack,
  input logic [15:0] data_in_hi, output logic [31:0] addr_out, output logic [15:0] data_write,
  output logic [1:0] busstate, output logic nWr, nUDS, nLDS
);
  initial begin halted = 0; nResetOut = 1; addr_out = 0; data_write = 0; busstate = 1; nWr = 1; nUDS = 1; nLDS = 1; end
endmodule

module tb_blit20;
  parameter int CLK_KHZ = 64800;
  localparam real HALF = 500000.0/CLK_KHZ;
  localparam int FB_W = 'h7C0000/4, WORDS = 'h40000/4, PIXELS = 1 << 20;   // framebuffer: first word, words, pixels
  localparam int WORK = 'h100000;                    // the CPU's own memory, 64 KiB
  logic mem_clk=0, cpu_clk=0, pix_clk=0; int ph=0;
  always #(HALF) begin
    mem_clk=~mem_clk;
    if (mem_clk) begin if (ph==0) cpu_clk=1; if (ph==2) cpu_clk=0; ph=(ph+1)%4; end
  end
  always #6.734 pix_clk=~pix_clk;
  logic cpu_reset=1, mem_reset=1, pix_reset=1, key_mode=0, key_depth2=0, short_run=1, uart_rx=1;
  wire [7:0] progress, gray; wire underrun, halted, reset_request, uart_tx, de, hsync, vsync;
  wire sd_clk, sd_mosi, sd_cs_n; wire sd_miso = 1;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o,dq_oe;
  nano_system #(.CLK_KHZ(CLK_KHZ)) dut(.*);
  sdram_fast ram(.clk(mem_clk),.*);

  // ---- rules that hold at every edge
  always @(posedge mem_clk) if (!mem_reset) begin
    if (dut.sdram.b_wtake && 32'(dut.sdram.at) < FB_W) $fatal(1, "BitBLT writes word %h, outside the framebuffer", dut.sdram.at);
    if (dut.b_req && 32'(dut.b_addr) < FB_W) $fatal(1, "BitBLT asks for word %h, outside the framebuffer", dut.b_addr);
    if (underrun) $fatal(1, "underrun at %0t", $realtime);
  end
  always @(posedge cpu_clk) if (!cpu_reset && dut.local_done) begin
    if (dut.m_state == 2'b11) $fatal(1, "register access passed a memory write");
    if (dut.bus_error) $fatal(1, "bus error at %h", dut.pa);
  end
  // Longest time from a CPU request to its grant, with the engine at work and at rest.
  realtime asked; bit asking = 0, with_blit, forcing = 0; real worst_busy = 0, worst_idle = 0;
  always @(posedge mem_clk) begin
    if (dut.c_req && !asking && dut.sdram.ready) begin asking = 1; asked = $realtime; with_blit = 0; end
    if (asking && dut.blit.state != 0) with_blit = 1;
    if (forcing) asking = 0;
    if (asking && dut.c_gnt) begin
      real w; w = $realtime - asked; asking = 0;
      if (with_blit) begin if (w > worst_busy) worst_busy = w; end else if (w > worst_idle) worst_idle = w;
    end
  end

  // ---- bus cycles
  task automatic cycle(input logic [1:0] st, input logic [31:0] at, input logic u, l, input logic [15:0] d, output logic [15:0] q);
    int n;
    dut.cpu.busstate <= #1 st; dut.cpu.addr_out <= #1 at; dut.cpu.nUDS <= #1 u; dut.cpu.nLDS <= #1 l;
    dut.cpu.data_write <= #4 d;
    n = 0;
    forever begin
      @(negedge cpu_clk); #(3*HALF);
      if (dut.cpu.clkena_in) begin q = dut.cpu.data_in; @(posedge cpu_clk); break; end
      @(posedge cpu_clk); if (++n > 3000) $fatal(1, "no acknowledge at %h", at);
    end
    dut.cpu.busstate <= #1 2'b01;
  endtask
  // Some idle cycles first, the last of them already showing the address, as the core does.
  task automatic gap(input logic [31:0] at);
    int g; g = $urandom_range(3);
    if (g > 0) begin
      dut.cpu.busstate <= #1 2'b01; dut.cpu.addr_out <= #1 $urandom;
      repeat (g - 1) @(posedge cpu_clk);
      dut.cpu.addr_out <= #1 at; @(posedge cpu_clk);
    end
  endtask
  task automatic read16(input logic [31:0] at, output logic [15:0] q);
    gap(at); cycle($urandom_range(1) != 0 ? 2'd2 : 2'd0, at, 0, 0, 0, q);
  endtask
  task automatic write16(input logic [31:0] at, input logic [15:0] d, input logic [1:0] lanes);
    logic [15:0] q; gap(at); cycle(2'd3, at, !lanes[1], !lanes[0], d, q);
  endtask
  task automatic reg16(int off, logic [15:0] d); write16(32'h40040000 + off, d, 3); endtask
  task automatic reg32(int off, logic [31:0] d); reg16(off, d[31:16]); reg16(off + 2, d[15:0]); endtask
  task automatic get32(int off, output logic [31:0] q); read16(32'h40040000 + off, q[31:16]); read16(32'h40040000 + off + 2, q[15:0]); endtask
  bit busy_seen;
  task automatic status(output bit busy);
    logic [31:0] q; get32('h10, q);
    if (q[31:16] != 0 || !q[2] || (q & ~32'hc) != 0) $fatal(1, "STATUS is %h", q);
    busy = q[3];
  endtask

  // ---- the CPU in its own memory
  logic [15:0] work [0:32767];
  int work_reads = 0;
  task automatic some_work;
    int i; logic [15:0] q, d; logic [31:0] at;
    i = $urandom_range(3) == 0 ? $urandom_range(32767) : 2048 * $urandom_range(5) + $urandom_range(15);
    at = WORK + 2*i + ($urandom_range(7) == 0 ? 32'h44000000 : 32'h0);
    if ($urandom_range(2) == 0) begin
      logic [1:0] l; l = 2'(1 + $urandom_range(2)); d = 16'($urandom);
      write16(at, d, l); if (l[1]) work[i][15:8] = d[15:8]; if (l[0]) work[i][7:0] = d[7:0];
    end else begin
      read16(at, q); work_reads++;
      if (q !== work[i]) $fatal(1, "own memory: read %h is %h, want %h", at, q, work[i]);
    end
  endtask

  // ---- the framebuffer and its model
  logic [31:0] model [0:WORDS-1], prior [0:WORDS-1];
  function automatic logic [31:0] fb_at(int off);    // address of byte off, by either window
    return ($urandom_range(3) == 0 ? 32'h447C0000 : 32'h007C0000) + off;
  endfunction
  function automatic logic [15:0] half(logic [31:0] w, int h); return h[0] ? w[15:0] : w[31:16]; endfunction
  // A read through the CPU of the 16-bit word h of the framebuffer, which must be right at once.
  int fb_reads = 0;
  task automatic look(int h, string what);
    logic [15:0] q; read16(fb_at(2*h), q); fb_reads++;
    if (q !== half(model[h/2], h)) $fatal(1, "%s: CPU reads %h at framebuffer byte %h, want %h", what, q, 2*h, half(model[h/2], h));
  endtask
  task automatic cpu_writes(int h, logic [15:0] d, logic [1:0] l);
    write16(fb_at(2*h), d, l);
    if (l[1]) model[h/2][h[0] ? 8 : 24 +: 8] = d[15:8];
    if (l[0]) model[h/2][h[0] ? 0 : 16 +: 8] = d[7:0];
  endtask
  task automatic compare(string what);
    for (int i = 0; i < WORDS; i++) if (ram.mem[FB_W + i] !== model[i])
      $fatal(1, "%s: framebuffer word %h is %h, want %h (was %h)", what, i, ram.mem[FB_W + i], model[i], prior[i]);
  endtask

  // ---- commands and their model. Bases and pitches in units of 32 bytes
  typedef struct { int op, rop, dx, dy, sx, sy, w, h, dbase, sbase, dp, sp, fg; } cmd_t;
  function automatic int dfirst(cmd_t c); return int'((longint'(c.dbase)*128 + longint'(c.dy)*c.dp*128 + c.dx) % PIXELS); endfunction
  function automatic int sfirst(cmd_t c); return int'((longint'(c.sbase)*128 + longint'(c.sy)*c.sp*128 + c.sx) % PIXELS); endfunction
  function automatic bit draws(cmd_t c); return c.op < 2 && c.w != 0 && c.h != 0; endfunction
  // What the contract leaves open: a picture that overlaps itself through the framebuffer, and overlap with two pitches.
  int mark [0:PIXELS-1]; int stamp = 0;
  function automatic bit is_defined(cmd_t c);
    int d, s, apart; bit overlap;
    if (!draws(c)) return 1;
    if (c.w > c.dp*128 || (c.h - 1)*c.dp*128 + c.w > PIXELS) return 0;
    if (c.op != 1) return 1;
    stamp++; d = dfirst(c); s = sfirst(c); overlap = 0;
    for (int y = 0; y < c.h; y++) for (int x = 0; x < c.w; x++) mark[(d + y*c.dp*128 + x) % PIXELS] = stamp;
    for (int y = 0; y < c.h && !overlap; y++) for (int x = 0; x < c.w; x++) if (mark[(s + y*c.sp*128 + x) % PIXELS] == stamp) overlap = 1;
    if (!overlap) return 1;
    apart = (d - s + PIXELS) % PIXELS; if (apart >= PIXELS/2) apart = PIXELS - apart;
    return c.dp == c.sp && apart + (c.h - 1)*c.dp*128 + c.w <= PIXELS;
  endfunction
  logic [1:0] src [0:PIXELS-1];
  function automatic void apply(cmd_t c);
    int d, s, n;
    if (!draws(c)) return;
    d = dfirst(c); s = sfirst(c); n = 0;
    for (int y = 0; y < c.h; y++) for (int x = 0; x < c.w; x++) begin      // all of the source first
      int p; p = (s + y*c.sp*128 + x) % PIXELS;
      src[n++] = c.op == 0 ? 2'(c.fg) : model[p/16][30 - 2*(p%16) +: 2];
    end
    n = 0;
    for (int y = 0; y < c.h; y++) for (int x = 0; x < c.w; x++) begin
      int p; logic [1:0] v, o;
      p = (d + y*c.dp*128 + x) % PIXELS; v = src[n++]; o = model[p/16][30 - 2*(p%16) +: 2];
      model[p/16][30 - 2*(p%16) +: 2] = c.rop == 0 ? v : c.rop == 1 ? v ^ o : c.rop == 2 ? v & o : v | o;
    end
  endfunction

  logic [31:0] longs [7];
  task automatic set_up(cmd_t c);
    longs = '{{16'(c.dy), 16'(c.dx)}, 32'(c.dbase) << 5, {16'(c.sy), 16'(c.sx)}, 32'(c.sbase) << 5,
              {16'(c.dp*32), 16'(c.sp*32)}, {16'(c.h), 16'(c.w)}, {28'd0, 2'($urandom), 2'(c.fg)}};
    for (int i = 0; i < 7; i++) reg32('h40 + 4*i, longs[i]);
  endtask
  function automatic logic [31:0] command(cmd_t c); return {27'd0, 1'($urandom), 2'(c.rop), 2'(c.op)}; endfunction
  task automatic check_registers;
    for (int i = 0; i < 7; i++) begin
      logic [31:0] q; get32('h40 + 4*i, q);
      if (q !== longs[i]) $fatal(1, "register %h reads %h, want %h", 'h40 + 4*i, q, longs[i]);
    end
    begin logic [31:0] q; get32('h5c, q); if (q !== 0) $fatal(1, "COMMAND reads %h", q); end
  endtask
  task automatic wait_done(int limit);
    bit busy; realtime t; t = $realtime;
    do begin
      repeat ($urandom_range(6)) some_work();
      status(busy);
      if ($realtime - t > limit * 1000.0) $fatal(1, "still busy after %0d us", limit);
    end while (busy);
  endtask

  // One of the 16-bit words of the destination.
  function automatic int a_word(cmd_t c);
    int p; p = dfirst(c) + $urandom_range(c.h > 0 ? c.h - 1 : 0)*c.dp*128 + $urandom_range(c.w > 0 ? c.w - 1 : 0);
    return (p % PIXELS) / 8;
  endfunction
  // A word read while the circuit works holds old or new pixels.
  task automatic glance(int h);
    logic [15:0] q; read16(fb_at(2*h), q);
    for (int p = 0; p < 8; p++) if (q[2*p +: 2] !== half(prior[h/2], h)[2*p +: 2] && q[2*p +: 2] !== half(model[h/2], h)[2*p +: 2])
      $fatal(1, "while busy: CPU reads %h at framebuffer byte %h, neither old nor new", q, 2*h);
  endtask

  task automatic run(cmd_t c, bit meddle, string what);
    int kept[$]; bit busy; bit big;
    big = draws(c) && c.w * c.h >= 20000;
    set_up(c);
    for (int k = $urandom_range(3); k > 0; k--) begin int h; h = a_word(c); look(h, what); kept.push_back(h); end
    if ($urandom_range(3) == 0) for (int k = $urandom_range(3); k >= 0; k--) begin        // just before COMMAND
      int h;
      h = $urandom_range(1) != 0 || c.op != 1 ? a_word(c) :
          ((sfirst(c) + $urandom_range(c.h > 0 ? c.h - 1 : 0)*c.sp*128 + $urandom_range(c.w > 0 ? c.w - 1 : 0)) % PIXELS) / 8;
      cpu_writes(h, 16'($urandom), 2'(1 + $urandom_range(2)));
    end
    for (int i = 0; i < WORDS; i++) prior[i] = model[i];
    apply(c);
    reg32('h5c, command(c));
    if (big) begin
      status(busy); if (!busy) $fatal(1, "not busy right after COMMAND of %0dx%0d", c.w, c.h);
      if (meddle) repeat (12) begin                       // ignored while busy, COMMAND too
        int off; off = 'h40 + 2*$urandom_range(15); reg16(off, 16'($urandom));
      end
      for (int k = 0; k < 6; k++) begin glance(a_word(c)); some_work(); end
    end
    wait_done(100000);
    foreach (kept[k]) look(kept[k], what);
    if (draws(c)) repeat (4) look(a_word(c), what);
    compare($sformatf("%s op %0d rop %0d %0dx%0d from %0d,%0d@%0d/%0d to %0d,%0d@%0d/%0d", what, c.op, c.rop,
      c.w, c.h, c.sx, c.sy, c.sbase, c.sp, c.dx, c.dy, c.dbase, c.dp));
    check_registers();
  endtask

  // ---- random commands
  int shifts[16], directions[3][3], n_wrap = 0, n_empty = 0, n_single = 0, n_big = 0;
  function automatic cmd_t some_command(bit big);
    cmd_t c; int pw, kind;
    forever begin
      c.op = $urandom_range(20) == 0 ? 2 + $urandom_range(1) : $urandom_range(3) < 3 ? 1 : 0;
      c.rop = $urandom_range(1) != 0 ? 0 : $urandom_range(3);
      c.dp = $urandom_range(2) == 0 ? 6 : 1 + $urandom_range(11); pw = c.dp*128;
      case ($urandom_range(12))
        0: c.w = 1;
        1, 2, 3: c.w = 1 + $urandom_range(39);
        4, 5, 6: c.w = 1 + $urandom_range(299);
        7: c.w = pw - $urandom_range(3);
        8: c.w = 16*(1 + $urandom_range(20)) + $urandom_range(2) - 1;
        9: c.w = 128*(1 + $urandom_range(3)) + $urandom_range(2) - 1;
        default: c.w = 1 + $urandom_range(pw - 1);
      endcase
      c.h = $urandom_range(3) == 0 ? 1 : $urandom_range(10) == 0 ? 1 + $urandom_range(60) : 1 + $urandom_range(8);
      if ($urandom_range(30) == 0) begin if ($urandom_range(1) != 0) c.w = 0; else c.h = 0; end
      if (big) begin
        c.op = $urandom_range(1); c.dp = 6 + $urandom_range(2); pw = c.dp*128;
        c.w = 300 + $urandom_range(pw - 300); c.h = 100 + $urandom_range(300);
      end
      c.dx = c.w < pw ? $urandom_range(pw - c.w) : $urandom_range(20);
      if ($urandom_range(20) == 0) c.dx = $urandom_range(65535);
      c.dy = $urandom_range(3) == 0 ? $urandom_range(10) : $urandom_range(1500);
      if ($urandom_range(30) == 0) c.dy = 65535 - $urandom_range(3);
      c.dbase = $urandom_range(3) == 0 ? 8191 - $urandom_range(40) : $urandom_range(8191);
      if ($urandom_range(4) == 0) begin c.dbase = (8192 - (c.dy*c.dp) % 8192 + 8192 - $urandom_range(3)) % 8192; end   // over the end
      c.fg = $urandom_range(3);
      kind = $urandom_range(3);
      if (kind <= 1) begin                             // the same picture, in any direction
        c.sbase = c.dbase; c.sp = c.dp;
        case ($urandom_range(3))
          0: c.sx = c.dx;
          1: c.sx = c.dx + $urandom_range(34) - 17;
          2: c.sx = c.dx + $urandom_range(600) - 300;
          default: c.sx = c.dx + 16*($urandom_range(4) - 2);
        endcase
        c.sy = c.dy + ($urandom_range(2) == 0 ? 0 : $urandom_range(30) - 15);
      end else if (kind == 2) begin                    // overlapping through the bases
        c.sp = c.dp; c.sbase = (c.dbase + 8192 + $urandom_range(40) - 20) % 8192;
        c.sx = c.dx + $urandom_range(20) - 10; c.sy = c.dy;
      end else begin                                   // anywhere
        c.sbase = (c.dbase + 4096 + $urandom_range(1000)) % 8192;
        c.sp = $urandom_range(10) == 0 ? 0 : 1 + $urandom_range(11);
        c.sx = $urandom_range(1200); c.sy = $urandom_range(100);
      end
      if (c.sx < 0) c.sx = 0;
      if (c.sy < 0) c.sy = 0;
      if (c.sx > 65535) c.sx = 65535;
      if (c.sy > 65535) c.sy = 65535;
      if (is_defined(c)) return c;
    end
  endfunction
  function automatic void count(cmd_t c);
    int d, s, ddx, ddy;
    if (!draws(c)) begin n_empty++; return; end
    d = dfirst(c); s = sfirst(c);
    if (c.w == 1 && c.h == 1) n_single++;
    if (d + (c.h - 1)*c.dp*128 + c.w > PIXELS) n_wrap++;
    if (c.op == 1) shifts[(s - d + PIXELS) % 16]++;
    ddx = c.sx - c.dx; ddy = c.sy - c.dy;
    if (c.op == 1 && c.sbase == c.dbase && c.sp == c.dp && ddx < c.w && -ddx < c.w && ddy < c.h && -ddy < c.h)
      directions[ddy > 0 ? 2 : ddy < 0 ? 0 : 1][ddx > 0 ? 2 : ddx < 0 ? 0 : 1]++;
  endfunction

  // ---- the display: a new depth and direction
  int vctl = 0;
  task automatic display(int turn, bit on, bit two);
    reg16(0, 16'(vctl & ~1)); repeat (10) @(posedge cpu_clk);
    vctl = (turn << 3) | (int'(two) << 2) | int'(on);
    reg16(0, 16'(vctl & ~1)); repeat (10) @(posedge cpu_clk);
    reg16(0, 16'(vctl));
  endtask

  // ---- stopped by the RESET instruction
  int n_stopped = 0, n_cut = 0;
  task automatic stopped(cmd_t c, int after);
    int changed, left; logic [31:0] q;
    set_up(c);
    for (int i = 0; i < WORDS; i++) prior[i] = model[i];
    apply(c);
    reg32('h5c, command(c));
    repeat (after) @(posedge cpu_clk);
    dut.cpu.nResetOut <= #1 0; repeat (2 + $urandom_range(100)) @(posedge cpu_clk); dut.cpu.nResetOut <= #1 1; @(posedge cpu_clk);
    wait_done(30);                                      // at once: only a request on its way is finished
    for (int i = 0; i < 16; i++) begin read16(32'h40040040 + 2*i, q[15:0]); if (q[15:0] !== 0) $fatal(1, "register %h not cleared", 'h40 + 2*i); end
    changed = 0; left = 0;
    for (int i = 0; i < WORDS; i++) begin
      logic [31:0] w; w = ram.mem[FB_W + i];
      for (int p = 0; p < 16; p++) if (w[2*p +: 2] !== prior[i][2*p +: 2] && w[2*p +: 2] !== model[i][2*p +: 2])
        $fatal(1, "after RESET word %h holds pixels of neither picture", i);
      if (w !== prior[i]) changed++;
      if (w !== model[i]) left++;
      model[i] = w;
    end
    n_stopped++; if (left != 0) n_cut++;
    for (int k = 0; k < 20; k++) look(a_word(c), "after RESET");
    display($urandom_range(2), 1, 1'($urandom));        // RESET switched it off
  endtask

  // ---- directed: the cache line, and the CPU's buffered write
  // Holds the controller back with refresh after refresh, so that both requests wait and the arbiter chooses between them.
  task automatic cache_and_order;
    cmd_t c; int d0, h, h2, h3; bit busy; logic [15:0] q;
    // 64 rows of 768 pixels, destination rows 100 to 163 from source rows 600 to 663
    c = '{op: 1, rop: 0, dx: 0, dy: 100, sx: 0, sy: 600, w: 768, h: 64, dbase: 0, sbase: 0, dp: 6, sp: 6, fg: 0};
    for (int k = 0; k < 4; k++) begin
      c.dy = 100 + 70*k; set_up(c);
      h = (dfirst(c) + 63*768 + 40) / 8;                 // in the last row, written last
      h2 = h - 20*96; h3 = h - 40*96;
      // The line is in the cache before; once the memory holds the new pixels, the CPU must get them, while busy too.
      look(h, "before");
      for (int i = 0; i < WORDS; i++) prior[i] = model[i];
      apply(c);
      if (half(prior[h/2], h) === half(model[h/2], h)) $fatal(1, "the test needs pixels that change");
      reg32('h5c, command(c));
      begin
        int t; t = 0;
        while (half(ram.mem[FB_W + h/2], h) !== half(model[h/2], h)) begin
          repeat (10) @(posedge cpu_clk);
          if (++t > 5000) begin compare("cache test, never written"); $fatal(1, "cache test: never written"); end
        end
      end
      look(h, "line kept at start");
      wait_done(2000); compare("cache test 1");
      // Read while busy, before it is written: must be gone when STATUS says not busy.
      c.sy = 700; c.dy += 3; set_up(c); h = (dfirst(c) + 63*768 + 40) / 8;
      for (int i = 0; i < WORDS; i++) prior[i] = model[i];
      apply(c);
      reg32('h5c, command(c));
      glance(h);
      wait_done(2000);
      look(h, "line kept at end"); compare("cache test 2");
      // Two lines read one after the other: only one may stay, and that one goes with the command.
      c.sy = 800; c.dy += 3; set_up(c); h = (dfirst(c) + 40) / 8; h2 = h + 20*96; h3 = h + 40*96;
      look(h, "two lines"); look(h2, "two lines"); look(h3, "two lines"); look(h, "two lines");
      apply(c); reg32('h5c, command(c)); wait_done(2000);
      look(h, "two lines"); look(h2, "two lines"); look(h3, "two lines"); compare("cache test 3");
    end
    // A register write right after a read that drops the other line must not be ignored: dropping is not being busy.
    for (int k = 0; k < 8; k++) begin
      logic [15:0] d;
      cycle(2'd2, 32'h007C0000 + 4*k, 0, 0, 0, q);
      cycle(2'd3, 32'h40040040, 0, 0, 16'(100 + k), d);
      cycle(2'd2, 32'h40040040, 0, 0, 0, q);
      if (q !== 16'(100 + k)) $fatal(1, "register write after a framebuffer read was ignored");
    end
    // A CPU write still on its way when COMMAND is written: BitBLT must read what it wrote.
    display(0, 0, 0);
    for (int k = 0; k < 20; k++) begin
      // Whole bytes in the destination: the circuit's first request reads the source, and it is its turn before the CPU's.
      c = '{op: 1, rop: 0, dx: 0, dy: 20, sx: 3, sy: 900, w: 32, h: 1, dbase: 0, sbase: 0, dp: 6, sp: 6, fg: 0};
      set_up(c); reg16('h5c, 0);
      h = sfirst(c) / 8 + 1;
      cpu_writes(h, ~half(model[h/2], h), 3);            // the CPU is now the last one served
      repeat (100) @(posedge cpu_clk);
      fork
        begin
          forcing = 1; force dut.sdram.refresh_due = 1'b1;
          repeat (60 + k) @(posedge mem_clk);
          release dut.sdram.refresh_due;
          repeat (100) @(posedge mem_clk); forcing = 0;
        end
        begin
          repeat (2) @(posedge cpu_clk);
          cpu_writes(h, 16'($urandom), 3);
          apply(c); reg16('h5e, 16'h0001);
        end
      join
      wait_done(100); compare("CPU write just before COMMAND");
    end
  endtask

  // ---- speed: 81 MHz, portrait picture with two bits on, CPU idle
  task automatic timed(cmd_t c, string what, real limit_us);
    realtime t; real us;
    set_up(c); apply(c); reg16('h5c, 0);
    reg16('h5e, 16'h0000 | 16'(c.op));
    t = $realtime; while (dut.blit.busy) @(posedge cpu_clk);
    us = ($realtime - t)/1000.0;
    compare(what);
    $display("speed %0d kHz %s: %0.1f us (limit %0.0f)", CLK_KHZ, what, us, limit_us);
    if (limit_us > 0 && us > limit_us) $fatal(1, "%s takes %0.1f us", what, us);
  endtask
  task automatic speed;
    cmd_t c;
    display(1, 1, 1);
    repeat (2) @(posedge vsync);
    c = '{op: 1, rop: 0, dx: 0, dy: 0, sx: 0, sy: 16, w: 720, h: 1264, dbase: 0, sbase: 0, dp: 6, sp: 6, fg: 2};
    timed(c, "copy 720x1264 by 16 lines up", 8000);
    c.w = 640; c.h = 465; c.sy = 15; timed(c, "copy 640x465 by 15 lines up", 3000);
    c.dx = 3; c.sx = 10; timed(c, "copy 640x465 by 15 lines up, 7 pixels left", 3000);
    c.op = 0; c.dx = 0; c.w = 720; c.h = 1280; timed(c, "fill 720x1280", 4000);
    c.w = 16; c.h = 16; timed(c, "fill 16x16", 10);
    c.dx = 5; timed(c, "fill 16x16 from x=5", 10);
    c.op = 1; c.sx = 100; c.sy = 100; c.w = 16; c.h = 16; timed(c, "copy 16x16", 0);
  endtask

  int seed, ncmd; logic [15:0] d;
  logic [31:0] whole [0:2097151];
  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("n=%d", ncmd)) ncmd = 1000;
    void'($urandom(seed));
    for (int i = 0; i < 2097152; i++) begin ram.mem[i] = $urandom; whole[i] = ram.mem[i]; end
    for (int i = 0; i < WORDS; i++) model[i] = ram.mem[FB_W + i];
    for (int i = 0; i < 32768; i++) work[i] = half(ram.mem[WORK/4 + i/2], i);
    repeat (8) @(posedge mem_clk); @(negedge cpu_clk); cpu_reset = 0; mem_reset = 0; @(negedge pix_clk) pix_reset = 0;
    wait (dut.sdram.ready); repeat (1100) @(posedge cpu_clk);
    read16(32'h41000000, d);                            // ends the ROM's place at 0
    reg16(2, 16'(23'h7C0000 / 128));
    display(1, 1, 1);
    if ($test$plusargs("speed")) begin
      speed();
      $display("PASS blit20 speed at %0d kHz", CLK_KHZ); $finish;
    end
    cache_and_order();
    display(2, 1, 1);
    // RESET in the middle of writes of a fill that reads nothing: what is still written has the command's colour.
    for (int k = 0; k < 8; k++) begin
      cmd_t c; c = '{op: 0, rop: 0, dx: 0, dy: 10 + 100*k, sx: 0, sy: 0, w: 768, h: 90, dbase: 0, sbase: 0, dp: 6, sp: 6, fg: 3};
      stopped(c, 60 + 13*k);
    end
    n_stopped = 0; n_cut = 0;
    for (int n = 0; n < ncmd; n++) begin
      cmd_t c; bit big;
      big = n % 19 == 7;
      c = some_command(big); count(c); n_big += int'(big);
      run(c, 1'($urandom), "random");
      if (n % 23 == 11) stopped(some_command(1), $urandom_range($urandom_range(1) != 0 ? 40 : 2000));
      if (n % 41 == 40) display($urandom_range(2), 1, 1'($urandom));
    end
    // Everything outside the framebuffer and the CPU's memory is as at the start.
    for (int i = 0; i < FB_W; i++) begin
      if (i >= WORK/4 && i < WORK/4 + 16384) begin
        if (ram.mem[i] !== {work[2*(i - WORK/4)], work[2*(i - WORK/4) + 1]}) $fatal(1, "own memory, word %h", i);
      end else if (ram.mem[i] !== whole[i]) $fatal(1, "word %h outside the framebuffer has changed", i);
    end
    compare("at the end");
    if (ncmd >= 500) begin
      for (int i = 0; i < 16; i++) if (shifts[i] == 0) $fatal(1, "no copy with shift %0d", i);
      for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) if (directions[y][x] == 0) $fatal(1, "no overlap %0d,%0d", x-1, y-1);
      if (n_wrap == 0 || n_empty == 0 || n_single == 0 || n_big == 0 || n_cut == 0) $fatal(1, "a case was not drawn");
    end
    if (worst_busy > 800 || worst_idle > 600) $fatal(1, "CPU waited %0.0f ns, without BitBLT %0.0f ns", worst_busy, worst_idle);
    $display("PASS blit20 %0d kHz seed=%0d: %0d commands (%0d big, %0d over the end, %0d empty, %0d single), %0d of %0d stopped midway, %0d CPU reads of the picture, %0d of its own; CPU waits %0.0f ns with BitBLT, %0.0f ns without",
      CLK_KHZ, seed, ncmd, n_big, n_wrap, n_empty, n_single, n_cut, n_stopped, fb_reads, work_reads, worst_busy, worst_idle);
    $finish;
  end
  initial begin #3s; $fatal(1, "timeout"); end
endmodule
