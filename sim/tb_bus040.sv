// Random CPU and DMA traffic through bus040 and l2_cache. Contract: docs/system/bus040.md. +seed +n
`timescale 1ns/1ps
module tb_bus040 #(parameter int FBB = 32'h1_0000);   // framebuffer bytes, 0 for none
  logic clk = 0, rst_n = 0, overlay = 1; always #5 clk = !clk;
  localparam int RAM = 32'h0040_0000, FB = 32'h0030_0000, WORDS = RAM / 4;
  localparam logic [31:0] WIN = 32'hFF80_0000;
  logic [31:0] mem[WORDS], ref_mem[WORDS];
  logic [31:0] a = 0, d_o = 0, d_i; logic [1:0] siz = 0, tt = 0; logic [2:0] tm = 0; logic rw_n = 1, ts_n = 1, lock_n = 1, ta_n, tea_n, tci_n, tbi_n, avec_n;
  logic dma_valid = 0, dma_write = 0, dma_burst = 0, dma_ready, dma_ack; logic [26:2] dma_addr = 0; logic [31:0] dma_wdata = 0; logic [3:0] dma_be = 0;
  logic dev_valid, dev_write, dev_rom, dev_ack = 0, dev_err = 0; logic [31:0] dev_addr, dev_wdata, dev_rdata = 0; logic [3:0] dev_be;
  logic l2_valid, l2_write, l2_burst, l2_bypass, l2_ready, l2_ack; logic [26:2] l2_addr; logic [31:0] l2_wdata, l2_rdata; logic [3:0] l2_be;
  logic m_valid, m_ready = 0, m_write, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  bus040 #(.RAM_BYTES(RAM), .ROM_BYTES(32'h1000), .FB_BASE(FB), .FB_BYTES(FBB)) dut(.*);
  l2_cache l2(.clk, .rst_n, .valid(l2_valid), .ready(l2_ready), .write(l2_write), .burst(l2_burst), .bypass(l2_bypass), .addr(l2_addr),
    .wdata(l2_wdata), .be(l2_be), .ack(l2_ack), .rdata(l2_rdata), .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);

  int seed = 1, n = 60000, wait_left = 0, devs = 0, dev_wait = 0, errs = 0, cpu_n = 0, dma_n = 0, locks = 0, over = 0; longint cyc = 0;
  logic outstanding = 0; logic [26:5] r_line;
  always @(posedge clk) begin                       // memory
    cyc <= cyc + 1; m_rvalid <= 0; m_ready <= $urandom_range(3) != 0;
    if (outstanding && wait_left > 0) wait_left--;
    if (m_valid && m_ready) begin
      if (m_write) begin
        for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[{m_addr[21:5], 3'(i / 4)}][31 - 8*(i % 4) -: 8] = m_wdata[255 - 8*i -: 8];
      end else begin outstanding = 1; r_line = m_addr; wait_left = $urandom_range(10); end
    end
    if (outstanding && wait_left == 0) begin
      m_rvalid <= 1; outstanding = 0; for (int i = 0; i < 8; i++) m_rdata[255 - 32*i -: 32] <= mem[{r_line[21:5], 3'(i)}];
    end
  end
  // device: its answer depends on address and count; the bench knows both
  logic dv = 0; logic [69:0] dh; wire [69:0] dn = {dev_write, dev_rom, dev_addr, dev_write ? dev_wdata : 32'd0, dev_be};
  function automatic logic [31:0] devval(logic [31:0] x, int k); return x * 32'h01000193 ^ 32'(k); endfunction
  always @(posedge clk) begin
    dev_ack <= 0; dev_err <= 0; dev_rdata <= $urandom;
    if (dev_valid && dv && dn !== dh) $fatal(1, "device access changed");
    dv <= dev_valid && !(dev_ack || dev_err); dh <= dn;
    if (dev_valid && !dev_ack && !dev_err) begin
      if (dev_wait == 0) begin
        if (dev_addr[11:8] == 4'hE) dev_err <= 1; else dev_ack <= 1;
        dev_rdata <= devval(dev_addr, devs); devs = devs + 1; dev_wait = $urandom_range(6);
      end else dev_wait--;
    end
  end
  // rules of sharing
  int dma_turns = 0, cpu_turns = 0;
  always @(posedge clk) if (rst_n) begin
    if (dma_valid && dma_ready && !lock_n) $fatal(1, "DMA started under LOCK");
    if (l2_valid && l2_ready) begin
      if (dut.pick_dma) begin cpu_turns = 0; if (dut.cpu_wants) begin dma_turns++; if (dma_turns > 1) $fatal(1, "the CPU waits for more than one request"); end end
      else begin dma_turns = 0; if (dma_valid && lock_n) begin cpu_turns++; if (cpu_turns > 1) $fatal(1, "DMA waits for more than one request"); end else cpu_turns = 0; end
    end
    if (dma_ack && !ta_n && !dut.answer) $fatal(1, "one ack for two");
    // both framebuffer addresses: the same RAM, never looked up
    if (l2_valid && l2_bypass !== (FBB != 0 && 32'({l2_addr, 2'd0}) - FB < FBB && 32'({l2_addr, 2'd0}) >= FB)) $fatal(1, "bypass %b at %h", l2_bypass, {l2_addr, 2'd0});
    if (l2_valid && !dut.pick_dma && in_window(a) && l2_addr !== 25'((FB + (a - WIN)) >> 2)) $fatal(1, "window %h goes to %h", a, {l2_addr, 2'd0});
  end
  function automatic logic in_window(logic [31:0] x); return x >= WIN && x - WIN < FBB; endfunction
  function automatic logic is_memory(logic [31:0] x); return x < RAM || in_window(x); endfunction
  function automatic logic [19:0] word_index(logic [31:0] y); return in_window(y) ? 20'((FB + (y - WIN)) >> 2) : y[21:2]; endfunction

  function automatic logic [31:0] place();          // few lines, in RAM or framebuffer
    automatic logic [31:0] x = {10'd0, 3'($urandom), 9'h010, 6'($urandom_range(31)), 4'd0} & 32'h3FFFFF;
    x = {12'd0, 2'($urandom), 3'($urandom), 5'd1, 10'($urandom)};
    if ($urandom_range(7) == 0) x = FB + 32'($urandom_range(255));
    if ($urandom_range(3) == 0) x = FB + 32'($urandom_range(255));
    return x;
  endfunction
  function automatic logic [31:0] cpu_place();      // the framebuffer also through its window
    logic [31:0] x; x = place();
    if (FBB != 0 && x >= FB && x - FB < FBB && $urandom_range(1) != 0) x = WIN + (x - FB);
    return x;
  endfunction
  // one 68040 transfer; signals change after the rising edge, are sampled at the falling edge before the next
  logic [31:0] got[4]; logic err, tci, tbi, avec; int beats; longint t0; int took;
  task automatic transfer(logic rd, logic [31:0] x, logic [1:0] s, t, logic [2:0] m, logic [31:0] w[4]);
    @(negedge clk); a = x; rw_n = rd; siz = s; tt = t; tm = m; ts_n = 0; d_o = w[x[3:2]]; if (s != 3) d_o = w[0];
    beats = 0; err = 0; t0 = cyc;
    forever begin
      @(negedge clk); ts_n = 1;                     // sampled here: valid until the next rising edge
      if (cyc - t0 > 2000) $fatal(1, "no answer at %h", x);
      while (ta_n && tea_n) begin @(negedge clk); if (cyc - t0 > 2000) $fatal(1, "no answer at %h", x); end
      if (beats == 0) begin took = int'(cyc - t0); tci = !tci_n; tbi = !tbi_n; avec = !avec_n; end
      if (!tea_n) begin err = 1; break; end
      got[beats] = d_i; if (!rd) put(x, s, beats, d_o, t < 2 && is_memory(x));
      else if (t < 2 && is_memory(x) && !(overlay && x < 'h1000)) expect_ram(x, s, beats, d_i);
      beats++; if (s != 3 || beats == 4 || tbi) break;
      @(posedge clk); #1 d_o = w[2'(x[3:2] + 2'(beats))];
    end
    @(posedge clk); #1 d_o = $urandom; a = $urandom;
    cpu_n++;
  endtask
  function automatic logic [31:0] beat_addr(logic [31:0] x, int b); return {x[31:4], 2'(x[3:2] + 2'(b)), x[1:0]}; endfunction
  function automatic void put(logic [31:0] x, logic [1:0] s, int b, logic [31:0] v, logic is_ram);
    automatic logic [31:0] y = beat_addr(x, b); automatic logic [3:0] l = s == 1 ? 4'b1000 >> x[1:0] : s == 2 ? (x[1] ? 4'b0011 : 4'b1100) : 4'hF;
    if (is_ram) for (int k = 0; k < 4; k++) if (l[3-k]) ref_mem[word_index(y)][31 - 8*k -: 8] = v[31 - 8*k -: 8];
  endfunction
  function automatic void expect_ram(logic [31:0] x, logic [1:0] s, int b, logic [31:0] v);
    automatic logic [31:0] y = beat_addr(x, b);
    if (v !== ref_mem[word_index(y)]) $fatal(1, "CPU read %h: got %h, want %h", y, v, ref_mem[word_index(y)]);
  endfunction

  logic [31:0] w[4], x, y0; int k, c; logic [1:0] s; logic rd;
  // First and last byte, written through one address and read through the other; one past the end is no memory.
  task automatic window_ends;
    logic [31:0] o[2]; logic [7:0] v;
    o = '{32'd0, 32'(FBB - 1)};
    for (int i = 0; i < 2; i++) for (int way = 0; way < 2; way++) begin
      v = 8'($urandom); for (int j = 0; j < 4; j++) w[j] = {4{v}};
      transfer(0, (way == 0 ? WIN : 32'(FB)) + o[i], 1, 0, 5, w); if (err) $fatal(1, "framebuffer write refused");
      transfer(1, (way == 0 ? 32'(FB) : WIN) + o[i], 1, 0, 5, w);
      if (err || got[0][31 - 8*o[i][1:0] -: 8] !== v) $fatal(1, "framebuffer byte %h does not arrive at its other address", o[i]);
    end
    transfer(1, WIN + FBB - 16, 3, 0, 5, w); if (err || beats != 4 || tbi) $fatal(1, "burst through the window");
    device(WIN + FBB, 1, 0, 0); device(WIN - 4, 0, 0, 0);
  endtask
  task automatic device(logic [31:0] y, logic r, logic [1:0] z, logic is_rom);
    for (int i = 0; i < 4; i++) w[i] = $urandom;
    c = devs; transfer(r, y, z, 0, 5, w);
    if (devs != c + 1) $fatal(1, "device accessed %0d times at %h", devs - c, y);
    if (!tci || !err && (beats != 1 || !tbi)) $fatal(1, "device answer without TCI and TBI");
    if (err != (y[11:8] == 4'hE) || !err && r && got[0] !== devval(y, c)) $fatal(1, "device answer at %h", y);
    if (dh[68] != is_rom || dh[67:36] != y || dh[69] == r || !r && dh[35:4] != (z == 3 ? w[y[3:2]] : w[0])) $fatal(1, "device saw a wrong access at %h", y);
    if (dh[3:0] != (z == 1 ? 4'b1000 >> y[1:0] : z == 2 ? (y[1] ? 4'b0011 : 4'b1100) : 4'hF)) $fatal(1, "device byte enables at %h", y);
  endtask
  task automatic hole(logic [31:0] y, logic r, logic [1:0] t, logic [2:0] m);
    for (int i = 0; i < 4; i++) w[i] = $urandom;
    c = devs; transfer(r, y, 0, t, m, w); if (!err || devs != c) $fatal(1, "no bus error at %h tt %0d", y, t); errs++;
  endtask

  initial begin                                     // the CPU
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", n)); void'($urandom(seed));
    for (int i = 0; i < WORDS; i++) begin mem[i] = 32'(i) * 32'h9E3779B1; ref_mem[i] = mem[i]; end
    repeat (5) @(negedge clk); rst_n = 1;
    device(0, 1, 0, 1); device(32'h4, 1, 3, 1); device(32'hFFC, 1, 0, 1);      // ROM below the first 4 KiB
    for (int i = 0; i < 4; i++) w[i] = $urandom;
    transfer(0, 32'h10, 0, 0, 5, w); transfer(1, 32'h1000, 0, 0, 5, w); if (err) $fatal(1, "RAM during overlay");
    overlay = 0; transfer(1, 32'h10, 0, 0, 5, w); transfer(1, 32'h10, 3, 0, 5, w); if (err || beats != 4) $fatal(1, "RAM after overlay");
    device(32'hFF000000, 1, 0, 0); device(32'hFFFFFFFC, 0, 0, 0); device(32'hFFFFFFFF, 1, 1, 0);
    transfer(1, RAM - 4, 0, 0, 5, w); if (err) $fatal(1, "last word of RAM");
    hole(RAM, 1, 0, 5); hole(RAM, 0, 0, 5); hole(32'hFEFFFFFC, 1, 0, 5); hole(32'h80000000, 1, 0, 1); hole(32'h08000000, 1, 0, 1);
    hole(32'h100, 1, 2, 3); hole(0, 1, 3, 0);
    if (FBB != 0) window_ends();
    else begin                                      // no window: a device address like any other
      device(WIN, 1, 0, 0); device(WIN + 4, 0, 0, 0);
    end
    for (int i = 1; i < 8; i++) begin transfer(1, 32'hFFFFFFFF, 1, 3, 3'(i), w); if (err || !avec || devs != c && 0) $fatal(1, "interrupt acknowledge"); end
    for (int i = 0; i < n; i++) begin
      for (int j = 0; j < 4; j++) w[j] = $urandom;
      x = cpu_place(); s = 2'($urandom); rd = 1'($urandom); if (s == 0 || s == 3) x[1:0] = 0; if (s == 2) x[0] = 0;
      k = $urandom_range(15);                       // inside case it would be drawn again for every branch
      case (k)
        0: begin
          y0 = {8'hFF, 12'($urandom), 12'($urandom)} & (s == 1 ? 32'hFFFFFFFF : s == 2 ? 32'hFFFFFFFE : 32'hFFFFFFFC);
          if (in_window(y0)) y0[23] = 0;
          device(y0, rd, s, 0);
        end
        1: hole(32'h00400000 + ($urandom & 32'h00FFFFFC), rd, 0, 5);
        2, 3: begin                                 // indivisible sequence
          x[1:0] = 0; @(negedge clk); lock_n = 0; locks++;
          transfer(1, x, 0, 0, 5, w); w[0] = got[0] + 1; if ($urandom_range(1) != 0) repeat ($urandom_range(8)) @(negedge clk);
          transfer(0, x, 0, 0, 5, w); lock_n = 1;
        end
        default: transfer(rd, x, s, $urandom_range(9) == 0 ? 2'd1 : 2'd0, 5, w);
      endcase
      if ($urandom_range(3) == 0) repeat ($urandom_range(12)) @(negedge clk);
    end
    over = 1; repeat (2000) @(negedge clk);
    for (int i = 0; i < FBB / 4; i++) if (mem[FB/4 + i] !== ref_mem[FB/4 + i]) $fatal(1, "framebuffer word %0d is not in memory", i);
    $display("PASS seed %0d: %0d CPU and %0d DMA transfers, %0d locked, %0d device, %0d refused", seed, cpu_n, dma_n, locks, devs, errs);
    $finish;
  end

  logic [31:0] y, v; logic bu; int q; longint t1;
  initial begin                                     // the DMA master
    repeat (3000) @(negedge clk);
    while (over == 0) begin
      if ($urandom_range(1) != 0) repeat ($urandom_range(20)) @(negedge clk);
      y = place(); y[1:0] = 0; bu = 1'($urandom); q = 0; @(negedge clk); t1 = cyc;
      dma_valid = 1; dma_write = 1'($urandom); dma_burst = bu; dma_addr = y[26:2]; dma_be = 4'($urandom); v = $urandom; dma_wdata = v; #1;
      while (!dma_ready) begin @(negedge clk); #1; if (cyc - t1 > 2000) $fatal(1, "DMA is not served"); end
      @(posedge clk); #1 dma_valid = 0;
      for (q = 0; q < (bu ? 4 : 1); q++) begin
        @(negedge clk); while (!dma_ack) begin @(negedge clk); if (cyc - t1 > 4000) $fatal(1, "DMA gets no ack"); end
        if (dma_write) begin for (int k = 0; k < 4; k++) if (bu || dma_be[3-k]) ref_mem[y[21:2]][31 - 8*k -: 8] = v[31 - 8*k -: 8]; end
        else if (l2_rdata !== ref_mem[y[21:2]]) $fatal(1, "DMA read %h: got %h, want %h", y, l2_rdata, ref_mem[y[21:2]]);
        y[3:2] = y[3:2] + 2'd1; @(posedge clk); #1 v = $urandom; dma_wdata = v;
      end
      dma_n++;
    end
  end
endmodule
