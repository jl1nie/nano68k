// SD controller with card model, bus040 and L2; the CPU works on neighbours of the DMA buffers. Contract: docs/system/m138k-devices.md. +seed +n
`timescale 1ns/1ps
module tb_sd_host;
  logic clk = 0, rst_n = 0; always #20 clk = !clk;
  localparam int RAM = 32'h0004_0000, WORDS = RAM / 4;
  logic [31:0] mem[WORDS], ref_mem[WORDS]; logic [WORDS-1:0] owned = 0;
  logic [31:0] a = 0, d_o = 0, d_i; logic [1:0] siz = 0; logic rw_n = 1, ts_n = 1, ta_n, tea_n, dev_reset = 0;
  logic dma_valid, dma_write, dma_burst, dma_ready, dma_ack; logic [26:2] dma_addr; logic [31:0] dma_wdata; logic [3:0] dma_be;
  logic dev_valid, dev_write, dev_ack, dev_err; logic [31:0] dev_addr, dev_wdata, dev_rdata; logic [3:0] dev_be;
  logic l2_valid, l2_write, l2_burst, l2_bypass, l2_ready, l2_ack; logic [26:2] l2_addr; logic [31:0] l2_wdata, l2_rdata; logic [3:0] l2_be;
  logic m_valid, m_ready = 0, m_write, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  bus040 #(.RAM_BYTES(RAM), .FB_BASE(32'h0700_0000)) adapter(.clk, .rst_n, .overlay(1'b0), .a, .d_o, .siz, .tt(2'd0), .tm(3'd5), .rw_n, .ts_n, .lock_n(1'b1), .d_i, .ta_n, .tea_n, .tci_n(), .tbi_n(), .avec_n(),
    .dma_valid, .dma_write, .dma_burst, .dma_ready, .dma_ack, .dma_addr, .dma_wdata, .dma_be, .dev_valid, .dev_write, .dev_rom(), .dev_addr, .dev_wdata, .dev_be, .dev_ack, .dev_err, .dev_rdata,
    .l2_valid, .l2_write, .l2_burst, .l2_bypass, .l2_ready, .l2_ack, .l2_addr, .l2_wdata, .l2_be, .l2_rdata);
  l2_cache l2_c(.clk, .rst_n, .valid(l2_valid), .ready(l2_ready), .write(l2_write), .burst(l2_burst), .bypass(l2_bypass), .addr(l2_addr),
    .wdata(l2_wdata), .be(l2_be), .ack(l2_ack), .rdata(l2_rdata), .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);
  logic irq, idle, sd_clk, sd_cmd_o, sd_cmd_oe, c_cmd_o, c_cmd_oe; logic [3:0] sd_dat_o, sd_dat_oe, c_dat_o, c_dat_oe;
  wire cmd = sd_cmd_oe ? sd_cmd_o : c_cmd_oe ? c_cmd_o : 1'b1; wire [3:0] dat = (sd_dat_o & sd_dat_oe) | (c_dat_o & c_dat_oe) | ~(sd_dat_oe | c_dat_oe);
  sd_host #(.RAM_BYTES(RAM)) dut(.clk, .rst_n, .dev_reset, .sel(dev_valid && dev_addr[31:12] == 20'hFF021), .we(dev_write), .addr(dev_addr[11:0]), .be(dev_be), .wdata(dev_wdata), .ack(dev_ack), .err(dev_err), .rdata(dev_rdata),
    .irq, .idle, .dma_valid, .dma_write, .dma_burst, .dma_ready, .dma_ack, .dma_addr, .dma_wdata, .dma_be, .dma_rdata(l2_rdata), .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i(cmd), .sd_dat_o, .sd_dat_oe, .sd_dat_i(dat));
  sd_native card(.sclk(sd_clk), .cmd, .dat, .cmd_o(c_cmd_o), .cmd_oe(c_cmd_oe), .dat_o(c_dat_o), .dat_oe(c_dat_oe));
  `include "l2_peek.svh"
  int seed = 1, n = 400, wait_left = 0, slow = 0, held = 0, bursts = 0, singles = 0; longint cyc = 0; logic outstanding = 0; logic [26:5] r_line;
  always @(negedge clk) if (rst_n && (sd_cmd_oe && c_cmd_oe || (sd_dat_oe & c_dat_oe) != 0)) $fatal(1, "two drivers on a line");
  always @(posedge clk) begin                       // memory; slow: DMA falls behind
    cyc <= cyc + 1; m_rvalid <= 0; m_ready <= $urandom_range(3) != 0; if (dut.hold) held++;
    if (outstanding && wait_left > 0) wait_left--;
    if (m_valid && m_ready) begin
      if (m_write) begin for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[{m_addr[17:5], 3'(i / 4)}][31 - 8*(i % 4) -: 8] = m_wdata[255 - 8*i -: 8]; end
      else begin outstanding = 1; r_line = m_addr; wait_left = $urandom_range(slow != 0 ? 400 : 12); end
    end
    if (outstanding && wait_left == 0) begin m_rvalid <= 1; outstanding = 0; for (int i = 0; i < 8; i++) m_rdata[255 - 32*i -: 32] <= mem[{r_line[17:5], 3'(i)}]; end
    if (dma_valid && dma_ready) begin
      if (dma_burst) bursts++; else singles++;
      if (dma_burst && dma_addr[3:2] != 0) $fatal(1, "burst inside a 16-byte block"); if (dma_be != 15) $fatal(1, "byte enables");
      for (int i = 0; i < (dma_burst ? 4 : 1); i++) if (!owned[dma_addr[17:2] + 16'(i)] || dma_addr[26:18] != 0) $fatal(1, "DMA outside the segments: %h", {dma_addr, 2'd0});
    end
  end

  // DMA protocol: a request stays until it is taken; the next one waits for all acks
  int acks = 0; logic waiting = 0; logic [59:0] req; wire [59:0] now = {dma_write, dma_burst, dma_addr, dma_write ? dma_wdata : 32'd0};
  always @(posedge clk) if (rst_n) begin
    if (waiting && (!dma_valid || now != req)) $fatal(1, "DMA request withdrawn or changed");
    waiting <= dma_valid && !dma_ready; req <= now;
    if (dma_valid && acks != 0) $fatal(1, "DMA request while %0d acks are open", acks);
    if (dma_ack) acks--; if (dma_valid && dma_ready) acks = dma_burst ? 4 : 1;
  end
  logic [31:0] got[4]; logic err;
  task automatic transfer(logic rd, logic [31:0] x, logic [1:0] s, logic [31:0] w[4]);
    longint t0; t0 = cyc; @(negedge clk); a = x; rw_n = rd; siz = s; ts_n = 0; d_o = w[s == 3 ? x[3:2] : 0]; err = 0;
    for (int b = 0; b < (s == 3 ? 4 : 1); b++) begin
      @(negedge clk); ts_n = 1; while (ta_n && tea_n) begin @(negedge clk); if (cyc - t0 > 5000) $fatal(1, "no answer at %h", x); end
      if (!tea_n) begin err = 1; break; end got[b] = d_i; @(posedge clk); #1 d_o = w[2'(x[3:2] + 2'(b + 1))];
    end
    if (err) begin @(posedge clk); #1; end a = $urandom; d_o = $urandom;
  endtask
  logic [31:0] w4[4], v;
  localparam logic [31:0] S = 32'hFF021000;
  task automatic wr(int o, logic [31:0] x); w4[0] = x; transfer(0, S + o, 0, w4); if (err) $fatal(1, "write error at %h", o); endtask
  task automatic rd(int o); transfer(1, S + o, 0, w4); if (err) $fatal(1, "read error at %h", o); v = got[0]; endtask
  task automatic want(int o, logic [31:0] x, string what); rd(o); if (v !== x) $fatal(1, "%s: offset %0h is %h, want %h", what, o, v, x); endtask
  task automatic neighbour;                         // RAM the controller does not own; same cache lines
    logic [31:0] x; logic [1:0] s; int k;
    x = $urandom_range(3) != 0 && nseg > 0 ? sa[$urandom_range(nseg - 1)] - 16 + 4 * $urandom_range(7) + ($urandom_range(1) != 0 ? 32'(sl[0]) : 0) : $urandom; x = x & (RAM - 4); s = $urandom_range(2) == 0 ? 3 : 0; k = x[17:2];
    if (s == 3) begin if (owned[{k[15:2], 2'd0} +: 4] != 0) return; end else if (owned[k]) return;
    for (int i = 0; i < 4; i++) w4[i] = $urandom;
    if ($urandom_range(1) != 0) begin transfer(1, x, s, w4); for (int i = 0; i < (s == 3 ? 4 : 1); i++) if (got[i] !== ref_mem[{k[15:2], 2'(k[1:0] + 2'(i))}]) $fatal(1, "CPU reads %h at %h", got[i], x); end
    else begin transfer(0, x, s, w4); if (s == 0) ref_mem[k] = w4[0]; else for (int i = 0; i < 4; i++) ref_mem[{k[15:2], 2'(i)}] = w4[i]; end
  endtask

  // segments
  int nseg = 0, sl[32], blen = 512, count, op_w = 0; logic [31:0] sa[32];
  task automatic segments(int total);
    int left, l, tries; logic ok; owned = 0; nseg = 0; left = total;
    while (left > 0) begin
      l = nseg == 31 || $urandom_range(3) == 0 ? left : 16 * $urandom_range($urandom_range(1) != 0 ? 4 : 64, 1); if (l > left) l = left; tries = 0;
      do begin sa[nseg] = 16 * $urandom_range((RAM - l) / 16); if ($urandom_range(15) == 0) sa[nseg] = (RAM - l) & ~15; ok = 1; for (int i = 0; i < l; i += 4) if (owned[(sa[nseg] + i) / 4]) ok = 0; tries++; if (tries > 1000) $fatal(1, "bench: no room"); end while (!ok);
      for (int i = 0; i < l; i += 4) owned[(sa[nseg] + i) / 4] = 1; sl[nseg] = l; wr(32'h100 + 8 * nseg, sa[nseg]); wr(32'h104 + 8 * nseg, l); nseg++; left -= l;
    end
  endtask
  function automatic int place(int k); int s; s = 0; while (k >= sl[s]) begin k -= sl[s]; s++; end return (sa[s] + k) / 4; endfunction   // word index of byte k of the transfer
  task automatic check_ram(string what);            // all of RAM, when nothing moves
    repeat (30) @(negedge clk); while (!l2_ready) @(negedge clk);
    for (int i = 0; i < WORDS; i++) if (ramword(i * 4) !== ref_mem[i]) $fatal(1, "%s: RAM %h is %h, want %h", what, i * 4, ramword(i * 4), ref_mem[i]);
  endtask

  localparam int R1 = 'h340, R1B = 'h740, R2 = 'h1C0, R3 = 'h40, READ = 'h1800, WRITE = 'h800;
  int st, polls;
  task automatic wait_done(int limit = 3_000_000);
    longint t0; t0 = cyc; polls = 0; do begin repeat ($urandom_range(4)) neighbour(); repeat ($urandom_range(60)) @(negedge clk); rd(12); polls++; if (cyc - t0 > limit) $fatal(1, "never done, status %b, cs %0d ds %0d m %0d d %0d", v, dut.cs, dut.ds, dut.m, dut.d); end while (v[0]);
    st = v; if (!v[1]) $fatal(1, "neither busy nor done"); if (dut.ie != irq) $fatal(1, "interrupt");
  endtask
  task automatic command(int c, logic [31:0] x, int flags, int expected = 2, string what = "command"); wr(4, x); wr(8, c | flags); wait_done(); if (st != expected) $fatal(1, "%s: CMD%0d status %b, want %b", what, c, st, expected); if (card.last_idx != c || card.last_arg != x) $fatal(1, "card got CMD%0d", card.last_idx); endtask
  task automatic setup(int nn, int four); wr(0, nn << 8 | 4 | 2 | four); command(55, 0, R1); command(6, four ? 2 : 0, R1); want(16, 32'h920, "response"); endtask
  task automatic tell(int l); command(16, l, R1); blen = l; endtask

  // one transfer with an optional fault in block k
  logic [7:0] ref_card[131072]; int blk, good, fault, k, expected, pick, nn, four, moment; logic is_read, aborted, hit;
  task automatic trans;
    int c; logic [31:0] x;
    segments(count * blen); blk = $urandom_range(131072 / blen - 1 - count); is_read = 1'($urandom); wr(32'h20, blen << 16 | count); wr(32'h24, 3000);
    k = $urandom_range(count - 1); good = count; expected = 2; card.at = k; card.f_line = four ? $urandom_range(3) : 0; card.f_bit = $urandom_range(blen * (four ? 2 : 8) + 15);
    case (fault)
      1: begin card.f_silent = 1; expected = 6; good = 0; end
      2: begin card.f_rcrc = $urandom_range(39, 1); expected = 10; good = 0; end
      3: begin card.f_ridx = 1; expected = 10; good = 0; end
      4: begin card.f_rend = 1; expected = 10; good = 0; end
      5: begin card.f_rtrans = 1; expected = 10; good = 0; end
      6: if (is_read) begin card.f_dcrc = 1; expected = 34; good = k; end else begin card.f_stat = $urandom_range(1) ? 3'b101 : 3'b110; expected = 34; good = k; end
      7: if (is_read) begin card.f_dend = 1; expected = 34; good = k; end else begin card.f_nostat = 1; expected = 18; good = k; end
      8: if (is_read) begin card.f_dsilent = 1; expected = 18; good = k; end else begin card.f_busy = 1; expected = 18; good = k; end
      default: ;
    endcase
    c = is_read ? (count > 1 ? 18 : 17) : (count > 1 ? 25 : 24); wr(4, blk); wr(8, c | R1 | (is_read ? READ : WRITE)); aborted = 0;
    if (fault == 9 || fault == 10) begin                       // abort or RESET at any moment
      moment = $urandom_range($urandom_range(1) ? 300 * (nn + 1) : 2 * (nn + 1) * (200 + count * blen * (four ? 2 : 8))); if ($urandom_range(1) != 0 && count > 1) begin   // or just after a block was counted, while its end is still in the buffer
        moment = $urandom_range(count - 1, 1); while (dut.blocks < moment && dut.busy) @(negedge clk); moment = $urandom_range(12); end
      repeat (moment) @(negedge clk); aborted = 1;
      if (fault == 9) wr(32'h2C, 0); else begin
        hit = $urandom_range(3) == 0;                 // mostly while a DMA request waits behind the CPU
        fork while (!hit) neighbour(); begin while (!hit && dut.busy && !(dma_valid && !dma_ready)) @(negedge clk); hit = 1; dev_reset = 1; repeat (512) @(negedge clk); dev_reset = 0; end join
      end
      if (fault == 9) begin wait_done(4000 * (nn + 1)); if (st != 2) $fatal(1, "abort ends with status %b", st); end
      else begin moment = 0; do begin rd(12); moment++; if (moment > 2000 * (nn + 1)) $fatal(1, "RESET does not end"); end while (v[0]); want(12, 0, "status after RESET"); want(0, 32'hFF00, "control after RESET"); want(8 * 4, 32'h02000001, "sizes after RESET"); end
      rd(32'h28); good = v; if (fault == 10) good = 0; if (good > count) $fatal(1, "count %0d", good);
    end else begin
      wr(4, 32'hDEAD); wr(0, 0); wr(32'h20, 0); wr(32'h100, 32'hFFFFFFF0);   // ignored while busy, unless it is over already
      wait_done(); if (st != expected) $fatal(1, "%s of %0d x %0d, fault %0d in block %0d: status %b, want %b", is_read ? "read" : "write", count, blen, fault, k, st, expected); if (is_read && fault >= 1 && fault <= 5) begin rd(32'h28); good = v; if (good > count) $fatal(1, "count %0d", good); end   // short blocks may come before the response
      want(32'h28, good, "block count"); if (fault == 0) want(16, 32'h900, "response");
      wr(12, 2); want(12, st & ~2, "only done cleared"); if (irq) $fatal(1, "interrupt not cleared"); wr(12, 32'h7E); want(12, 0, "cleared");
    end
    // what the counted blocks carried; the rest inside the segments may be anything
    for (int i = 0; i < count * blen; i++) if (is_read && i < good * blen) ref_mem[place(i)][31 - 8*(i % 4) -: 8] = ref_card[blk * blen + i];
      else if (!is_read && i < good * blen) ref_card[blk * blen + i] = ref_mem[place(i)][31 - 8*(i % 4) -: 8];
    repeat (30) @(negedge clk); while (!l2_ready) @(negedge clk);
    if (is_read) for (int i = good * blen; i < count * blen; i += 4) ref_mem[place(i)] = ramword(place(i) * 4);
    check_ram(is_read ? "read" : "write");
    if (card.f_busy) card.release_busy = 1;
    if (aborted && fault == 10) wr(0, nn << 8 | 6 | four);
    if (count > 1 || good != count || aborted) begin card.f_silent = 0; command(12, 0, R1B, 2, "after the transfer"); repeat (20) @(negedge clk); end
    card.f_dcrc = 0; card.f_dend = 0; card.f_dsilent = 0; card.f_nostat = 0; card.f_stat = 3'b010; card.f_rcrc = 0; card.f_ridx = 0; card.f_rend = 0; card.f_rtrans = 0; card.f_silent = 0; card.f_busy = 0; card.at = -1;
    if (!is_read) begin for (int i = good * blen; i < count * blen; i++) ref_card[blk * blen + i] = card.mem[blk * blen + i]; end
    for (int i = 0; i < 131072; i++) if (card.mem[i] !== ref_card[i]) $fatal(1, "card byte %0d is %h, want %h", i, card.mem[i], ref_card[i]);
    owned = 0; nseg = 0;
  endtask
  task automatic bad_segments(string what); int c; c = card.commands; wr(4, 0); wr(8, 17 | R1 | READ); wait_done(); if (st != 66 || card.commands != c) $fatal(1, "%s: status %b, %0d commands", what, st, card.commands - c); want(32'h28, 0, what); endtask

  longint t0; int faults[11], reads = 0, h0;
  initial begin
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("n=%d", n)); void'($urandom(seed));
    for (int i = 0; i < WORDS; i++) begin mem[i] = $urandom; ref_mem[i] = mem[i]; end for (int i = 0; i < 131072; i++) begin ref_card[i] = 8'($urandom); card.mem[i] = ref_card[i]; end for (int i = 0; i < 64; i++) card.rep[i] = 8'($urandom);
    repeat (5) @(negedge clk); rst_n = 1; repeat (1100) @(negedge clk);
    want(0, 32'hFF00, "control"); want(4, 0, "argument"); want(12, 0, "status"); want(32'h20, 32'h02000001, "sizes"); want(32'h24, 3000000, "timeout"); want(32'h28, 0, "count"); want(32'h30, 0, "unused"); want(32'h200, 0, "unused");
    for (int i = 0; i < 64; i++) wr(32'h100 + 4 * i, 32'(i) * 32'h9E3779B1); for (int i = 0; i < 64; i++) want(32'h100 + 4 * i, 32'(i) * 32'h9E3779B1, "segment"); transfer(1, S + 1, 1, w4); if (!err) $fatal(1, "byte access"); transfer(0, S + 2, 2, w4); if (!err) $fatal(1, "word access");
    if (card.clocks != 0) $fatal(1, "clock before it is on"); wr(32'h2C, 0); want(12, 0, "abort while idle");
    // identification at 390 kHz as in the specification
    wr(0, 32'h1F04); repeat (74 * 64) @(negedge clk); if (irq) $fatal(1, "irq"); command(0, 0, 0); command(8, 32'h1AA, R1); want(16, 32'h1AA, "CMD8");
    do begin command(55, 0, R1); command(41, 32'h40300000, R3); rd(16); end while (!v[31]); if (v != 32'hC0FF8000) $fatal(1, "OCR %h", v);
    command(2, 0, R2); want(32'h1C, card.CID[119:96], "CID"); want(32'h18, card.CID[95:64], "CID"); want(32'h14, card.CID[63:32], "CID"); want(32'h10, card.CID[31:0], "CID");
    command(3, 0, R1); want(16, 32'hB3680500, "RCA"); command(9, 32'hB3680000, R2); want(32'h10, card.CSD[31:0], "CSD"); want(32'h1C, card.CSD[119:96], "CSD");
    wr(0, 6); command(7, 32'hB3680000, R1B); command(13, 32'hB3680000, R1); if (!irq) $fatal(1, "no interrupt"); nn = 0; four = 0;
    // register reads of 8 and 64 bytes
    for (int j = 0; j < 4; j++) begin
      count = 1; blen = j % 2 ? 64 : 8; segments(blen); wr(32'h20, blen << 16 | 1); if (j % 2) command(6, 32'hFFFFF0, R1 | READ); else begin command(55, 0, R1); command(51, 0, R1 | READ); end
      for (int i = 0; i < blen; i++) ref_mem[place(i)][31 - 8*(i % 4) -: 8] = card.rep[i]; check_ram("register read"); owned = 0; nseg = 0; four = j >= 1; if (j == 1) setup(0, 1);
    end
    // refused segments and sizes
    wr(32'h20, 32'h02000001); for (int i = 0; i < 32; i++) begin wr(32'h100 + 8 * i, 32'(i) * 16); wr(32'h104 + 8 * i, 16); end
    begin automatic logic [31:0] good_a = 32'h1000;
      for (int i = 0; i < 13; i++) begin
        automatic logic [31:0] xa[13] = '{8, 4, RAM, RAM - 256, 32'hFFFFFF00, 32'h80001000, 0, 0, 0, 0, 0, 0, 1}, xl[13] = '{512, 512, 512, 512, 512, 512, 0, 528, 1024, 508, 513, 32'h80000200, 512};
        wr(32'h100, xa[i]); wr(32'h104, xl[i]); wr(32'h108, 0); wr(32'h10C, 0); bad_segments("bad first segment");
      end
      wr(32'h100, good_a); wr(32'h104, 8); wr(32'h108, 32'h2000); wr(32'h10C, 504); bad_segments("half unit before the end"); wr(32'h104, 256); wr(32'h10C, 272); bad_segments("too long in the second");
      wr(32'h20, 32'h02000040); for (int i = 0; i < 32; i++) wr(32'h104 + 8 * i, 512); bad_segments("more than 32 segments");
      wr(32'h104, 512); for (int i = 0; i < 9; i++) begin automatic logic [31:0] y[9] = '{32'h02000000, 32'h02000081, 32'h00000001, 32'h00100001, 32'h01000001, 32'h04000001, 32'h02008001, 32'h00090001, 32'h02000101}; wr(32'h20, y[i]); bad_segments("bad sizes"); end
    end
    // largest transfer, and 32 segments; speed of a sector stream with quick memory
    tell(512); count = 128; fault = 0; t0 = cyc; trans(); count = 1; trans();
    // random
    for (int i = 0; i < n; i++) begin
      if ($urandom_range(9) == 0) begin nn = $urandom_range(2) == 0 ? $urandom_range(7) : $urandom_range(1); four = $urandom_range(3) != 0; setup(nn, four); end
      if ($urandom_range(5) == 0) begin pick = $urandom_range(2); tell(pick == 0 ? 8 : pick == 1 ? 64 : 512); end
      slow = $urandom_range(4) == 0; count = $urandom_range(2) == 0 ? 1 : $urandom_range(blen == 512 ? 6 : 40, 2); fault = $urandom_range(1) == 0 ? 0 : $urandom_range(10, 1); faults[fault]++;
      trans(); if ($urandom_range(3) == 0) command(13, $urandom, R1); if (fault == 0 && $urandom_range(9) == 0) begin card.f_busy = 1; wr(32'h24, 500); command(7, 0, R1B, 18, "endless busy"); card.release_busy = 1; repeat (200) @(negedge clk); end
    end
    // a card that is gone
    card.f_silent = 1; command(13, 0, R1, 6, "no card"); wr(0, 0); repeat (600) @(negedge clk); h0 = card.clocks; repeat (100) @(negedge clk); if (card.clocks != h0) $fatal(1, "clock not off");
    for (int i = 0; i < 11; i++) if (faults[i] == 0 && n >= 400) $fatal(1, "fault %0d not tried", i); if (held < 1000 && n >= 400) $fatal(1, "the SD clock was never held");
    $display("PASS seed %0d: %0d clocks, %0d SD commands, %0d bursts, %0d single words, clock held for %0d", seed, cyc, card.commands, bursts, singles, held); $finish;
  end
endmodule
