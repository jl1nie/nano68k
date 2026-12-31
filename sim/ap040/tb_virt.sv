// NetBSD/virt68k on the AP68040: the devices of docs/system/m138k.md as bench models, a virtio disk (v1)
// and a memory with fixed, assumed latency. 25 MHz.
// +mem=IMAGE +disk=FILE (written to) +script=FILE +times=FILE +lat=N +burst=N +l2=1 +disklat=N +limit=MS
// Script lines: "expect TEXT", "send TEXT", "mark NAME", "pause MS".
`timescale 1ns/1ps
module tb_virt;
  localparam NS = 40;
  localparam MB = 32;
  logic clk = 0, rst_n = 0; always #20 clk = !clk;
  longint cyc = 0, retired = 0, limit = 0, mark = 0, markret = 0, busclocks = 0;
  int lat = 8, blat = 1, dlat = 5000, dsect = 1280;
  logic [31:0] mem[0:MB*262144-1];
  logic [31:0] a, dout, din; logic rw_n, ts_n, d_oe, halted, retire; logic [15:0] rinfo;
  logic [1:0] siz, tt; logic [2:0] tm; logic ta_n = 1, tea_n = 1, tci_n = 1, avec_n = 1; logic [2:0] ipl_n = 7;
  logic [31:0] pc; int pcs = 0, pcstep = 20000; string pcfile;
  ap68040 #(.DEBUG(1)) cpu(.clk, .bclk_en(1'b1), .rsti_n(rst_n), .a_i('1), .ts_n_i(1'b1), .rw_n_i(1'b1), .siz_i('0), .tt_i('0), .sc('0),
    .d_i(l2 != 0 ? b_di : din), .ta_n(l2 != 0 ? b_ta : ta_n), .tea_n(l2 != 0 ? b_tea : tea_n),
    .tci_n(l2 != 0 ? b_tci : tci_n), .tbi_n(l2 != 0 ? b_tbi : 1'b1), .ipl_n(l2 != 0 ? h_ipl_n : ipl_n), .avec_n(l2 != 0 ? b_avec : avec_n), .bg_n(1'b0), .bb_n_i(1'b1), .cdis_n(1'b1), .mdis_n(1'b1),
    .a_o(a), .a_oe(), .mi_n(), .ta_n_o(), .ta_oe(), .d_o(dout), .d_oe, .rw_n, .siz, .tt, .tm, .tln(), .upa(), .ciout_n(),
    .lock_n, .locke_n(), .ts_n, .tip_n(), .br_n(), .bb_n_o(), .bb_oe(), .rsto_n, .ipend_n(), .pst(), .dbg_pc(pc),
    .dbg_retire(retire), .dbg_rinfo(rinfo), .dbg_xgo(), .dbg_xvec(), .dbg_xpc(), .dbg_hfgo(), .dbg_hfld(), .dbg_hfa(), .dbg_hff(),
    .dbg_hfpc(), .dbg_ev(), .dbg_evpc(), .dbg_halted(halted));

  // ---- memory helpers
  function automatic logic inram(logic [31:0] x); return x < MB * 1048576; endfunction
  // With +l2=1 the CPU reaches memory and devices through rtl/system/bus040.sv and rtl/memory/l2_cache.sv. The devices then
  // reach RAM as DMA through L2 would, but without time, and only while L2 is idle and has nothing to store.
  int l2 = 0; logic lock_n, b_ta, b_tea, b_tci, b_tbi, b_avec; logic [31:0] b_di;
  // Interrupt controllers, timer, clock and control are then rtl/system/virt_devices.sv; console and disk stay models.
  logic dev_valid, dev_write, dev_ack, dev_err; logic [31:0] dev_addr, dev_wdata, dev_rdata; logic [3:0] dev_be;
  logic x_valid, x_ack = 0; logic [31:0] x_rdata = 0, lines[1:6]; logic [2:0] h_ipl_n; logic h_restart, h_stopped, h_panicked, rsto_n;
  always_comb for (int i = 1; i <= 6; i++) lines[i] = i < 6 ? raw[i] : 0;
  virt_devices #(.NS(NS), .RAM_BYTES(MB * 1048576)) devices(.clk, .rst_n, .dev_reset(!rsto_n), .dev_valid, .dev_write, .dev_rom(1'b0), .dev_addr,
    .dev_wdata, .dev_be, .dev_ack, .dev_err, .dev_rdata, .x_valid, .x_ack, .x_err(1'b0), .x_rdata, .irq(lines), .ipl_n(h_ipl_n), .drained(1'b1),
    .keys('0), .key_down(1'b0), .overlay(), .restart(h_restart), .stopped(h_stopped), .panicked(h_panicked), .progress());
  logic c_valid, c_ready, c_write, c_burst, c_bypass, c_ack; logic [26:2] c_addr; logic [31:0] c_wdata, c_rdata; logic [3:0] c_be;
  logic mv, mw, mr = 0, mrv = 0, mbusy = 0; logic [26:5] ma; logic [255:0] mwd, mrd; logic [31:0] mbe; int mwait = 0; longint fetches = 0, stores = 0;
  wire l2_quiet = l2 == 0 || (c_ready && !c_valid && !l2_c.store_pending);
  bus040 #(.RAM_BYTES(MB * 1048576), .FB_BYTES(0)) adapter(.clk, .rst_n(rst_n && l2 != 0), .overlay(1'b0), .a, .d_o(dout), .siz, .tt, .tm, .rw_n,
    .ts_n(ts_n || l2 == 0), .lock_n, .d_i(b_di), .ta_n(b_ta), .tea_n(b_tea), .tci_n(b_tci), .tbi_n(b_tbi), .avec_n(b_avec), .dma_valid(1'b0), .dma_write(1'b0),
    .dma_burst(1'b0), .dma_ready(), .dma_ack(), .dma_addr('0), .dma_wdata('0), .dma_be('0), .dev_valid, .dev_write, .dev_rom(), .dev_addr, .dev_wdata,
    .dev_be, .dev_ack, .dev_err, .dev_rdata, .l2_valid(c_valid), .l2_write(c_write), .l2_burst(c_burst), .l2_bypass(c_bypass), .l2_ready(c_ready),
    .l2_ack(c_ack), .l2_addr(c_addr), .l2_wdata(c_wdata), .l2_be(c_be), .l2_rdata(c_rdata));
  l2_cache l2_c(.clk, .rst_n, .valid(c_valid), .ready(c_ready), .write(c_write), .burst(c_burst), .bypass(c_bypass), .addr(c_addr), .wdata(c_wdata),
    .be(c_be), .ack(c_ack), .rdata(c_rdata), .m_valid(mv), .m_ready(mr), .m_write(mw), .m_addr(ma), .m_wdata(mwd), .m_be(mbe), .m_rvalid(mrv), .m_rdata(mrd));
  always @(posedge clk) begin
    x_ack <= 0;
    if (x_valid && !x_ack && l2_quiet) begin
      x_ack <= 1; if (dev_write) devwrite(dev_addr, dev_wdata); else x_rdata <= devread(dev_addr);
    end
    if (l2 != 0 && over == 0 && (h_restart || h_stopped)) begin $display("\nCONTROL %0d", h_restart ? 1 : h_panicked ? 3 : 2); over = 1; end
    if (rst_n && l2 != 0 && !b_tea) begin buserr++; $display("\nBUS ERROR %h rw=%0d tm=%0d", a, rw_n, tm); end
  end
  always @(posedge clk) begin                       // the memory: lat clocks for a line, lat clocks busy after a write
    mrv <= 0; mr <= 0;
    if (mbusy) begin
      if (mwait > 1) mwait <= mwait - 1;
      else begin mbusy <= 0; if (mrd_wanted) begin mrv <= 1; for (int i = 0; i < 8; i++) mrd[255 - 32*i -: 32] <= mem[{ma_q, 3'(i)}]; end end
    end else if (mv && !mr) mr <= 1;
    if (mv && mr) begin
      mbusy <= 1; mwait <= lat - 2; mrd_wanted <= !mw; ma_q <= ma;
      if (mw) begin stores <= stores + 1; for (int i = 0; i < 32; i++) if (mbe[31-i]) mem[{ma, 3'(i / 4)}][31 - 8*(i % 4) -: 8] = mwd[255 - 8*i -: 8]; end
      else fetches <= fetches + 1;
    end
  end
  logic mrd_wanted = 0; logic [26:5] ma_q;
  `include "../l2_peek.svh"
  function automatic logic [7:0] rb(logic [31:0] x); automatic logic [31:0] v = l2 != 0 ? ramword(x) : mem[x[31:2]]; return v[31 - 8*x[1:0] -: 8]; endfunction
  function automatic logic [15:0] rh(logic [31:0] x); return {rb(x), rb(x+1)}; endfunction
  function automatic logic [31:0] rl(logic [31:0] x); return {rh(x), rh(x+2)}; endfunction
  function automatic void wb(logic [31:0] x, logic [7:0] v); automatic logic [31:0] o = l2 != 0 ? ramword(x) : mem[x[31:2]]; o[31 - 8*x[1:0] -: 8] = v; if (l2 != 0) ramput(x, o); else mem[x[31:2]] = o; endfunction
  function automatic void wh(logic [31:0] x, logic [15:0] v); wb(x, v[15:8]); wb(x+1, v[7:0]); endfunction
  function automatic void wl(logic [31:0] x, logic [31:0] v); wh(x, v[31:16]); wh(x+2, v[15:0]); endfunction

  // ---- devices
  logic [31:0] enable[1:6]; logic [31:0] raw[1:6];
  longint now, skew[2], alarm[2]; logic running[2], pend[2], ien[2]; logic [31:0] ahi[2], thi[2];
  logic ttyint = 0; logic [31:0] ttyptr = 0, ttylen = 0; byte rx[$];
  int disk; logic [31:0] status = 0, qpage = 4096, qalign = 4096, qpfn = 0, isr = 0, fsel = 0; longint sectors, dones[$];
  logic [15:0] lastavail = 0; localparam QN = 64; longint nreq = 0, nsect = 0;
  assign now = cyc * NS;
  always_comb begin
    for (int i = 1; i <= 6; i++) raw[i] = 0;
    raw[1][31] = ttyint && rxcount != 0;
    raw[2][0] = isr != 0;
    raw[6][0] = pend[0] && ien[0]; raw[6][1] = pend[1] && ien[1];
  end
  int rxcount = 0;

  function automatic logic [31:0] devread(logic [31:0] x);
    automatic int n = int'(x[15:12]);
    if (x[31:12] < 20'hFF006) begin
      n++;
      case (x[7:0])
        8'h00: return $countones(raw[n] & enable[n]);
        8'h04: return raw[n] & enable[n];
        default: return 0;
      endcase
    end
    if (x[31:12] == 20'hFF006 || x[31:12] == 20'hFF007) begin
      automatic int k = int'(x[12]); automatic longint t = now + skew[k];
      case (x[7:0])
        8'h00: begin thi[k] = t[63:32]; return t[31:0]; end
        8'h04: return thi[k];
        8'h08: return alarm[k][31:0];
        8'h0C: return alarm[k][63:32];
        8'h10: return ien[k];
        8'h18: return running[k];
        default: return 0;
      endcase
    end
    if (x[31:12] == 20'hFF008) return x[7:0] == 8'h04 ? rxcount : x[7:0] == 8'h20 ? 1 : 0;
    if (x[31:12] == 20'hFF009) return x[7:0] == 0 ? 1 : 0;
    if (x[31:9] == 23'(32'hFF010000 >> 9)) case (x[8:0])
      9'h000: return 32'h74726976;
      9'h004: return 1;
      9'h008: return 2;
      9'h010: return fsel == 0 ? 32'h4 : 0;                          // SEG_MAX
      9'h034: return QN;
      9'h040: return qpfn;
      9'h060: return isr;
      9'h070: return status;
      9'h100: return sectors[63:32];
      9'h104: return sectors[31:0];
      9'h10C: return 30;
      default: return 0;
    endcase
    return 0;
  endfunction

  function automatic void putch(byte c);
    if (c == 10) begin $fwrite(times, "%0.3f %s\n", now / 1e9, line); $fflush(times); line = ""; end
    else if (c != 13) begin line = {line, string'(c)}; seen = {seen, string'(c)}; end
    if (seen.len() > 400) seen = seen.substr(200, seen.len() - 1);
    if (c == 10) seen = {seen, "\n"};
    $write("%c", c); if (c == 10) $fflush();
  endfunction

  byte sect[512]; logic [47:0] usedid[$];
  function automatic void request(logic [15:0] head);
    automatic logic [31:0] desc = qpfn * qpage, d = desc + 16 * head, p, n, typ;
    automatic longint s; automatic int f, count = 0, r; automatic byte st = 0;
    typ = rl(rl(d + 4)); s = {rl(rl(d + 4) + 8), rl(rl(d + 4) + 12)};
    if (typ < 2) r = $fseek(disk, 32'(s * 512), 0);
    forever begin
      f = rh(d + 12); if (!f[0]) break;
      d = desc + 16 * rh(d + 14); p = rl(d + 4); n = rl(d + 8); f = rh(d + 12);
      if (!f[0]) break;
      for (int i = 0; i < n; i += 512) begin
        if (typ == 0) begin r = $fread(sect, disk); if (r != 512) st = 1; for (int j = 0; j < 512; j++) wb(p + i + j, sect[j]); count += 512; end
        else if (typ == 1) for (int j = 0; j < 512; j += 4) $fwrite(disk, "%u", {rb(p+i+j+3), rb(p+i+j+2), rb(p+i+j+1), rb(p+i+j)});
      end
      nsect += n / 512; dones[$] = dones[$] + longint'(n / 512 * dsect);
    end
    if (typ == 4) $fflush(disk); else if (typ > 4) st = 2;
    wb(p_status(d), st);
    usedid.push_back({head, 32'(count + 1)});
    nreq++;
  endfunction
  function automatic logic [31:0] p_status(logic [31:0] d); return rl(d + 4); endfunction

  function automatic void finish_one();                               // the ring shows a request when its time has passed
    automatic logic [31:0] desc = qpfn * qpage, u = (desc + 16*QN + 4 + 2*QN + 2 + qalign - 1) & ~(qalign - 1);
    automatic logic [15:0] i = rh(u + 2); automatic logic [47:0] e = usedid.pop_front();
    void'(dones.pop_front());
    wl(u + 4 + 8 * (i % QN), {16'h0, e[47:32]}); wl(u + 8 + 8 * (i % QN), e[31:0]); wh(u + 2, i + 1); isr = isr | 1;
  endfunction

  function automatic void devwrite(logic [31:0] x, logic [31:0] v);
    automatic int n = int'(x[15:12]) + 1;
    if (x[31:12] < 20'hFF006) case (x[7:0])
      8'h08: enable[n] = 0;
      8'h0C: enable[n] &= ~v;
      8'h10: enable[n] |= v;
      default: ;
    endcase
    else if (x[31:12] == 20'hFF006 || x[31:12] == 20'hFF007) begin
      automatic int k = int'(x[12]);
      case (x[7:0])
        8'h00: skew[k] = {thi[k], v} - now;
        8'h04: thi[k] = v;
        8'h08: begin alarm[k] = {ahi[k], v}; running[k] = 1; end
        8'h0C: ahi[k] = v;
        8'h10: ien[k] = v[0];
        8'h14: running[k] = 0;
        8'h1C: pend[k] = 0;
        default: ;
      endcase
    end else if (x[31:12] == 20'hFF008) case (x[7:0])
      8'h00: putch(v[7:0]);
      8'h08: case (v)
        0: ttyint = 0;
        1: ttyint = 1;
        2: for (int i = 0; i < ttylen; i++) putch(rb(ttyptr + i));
        3: begin for (int i = 0; i < ttylen && rx.size() != 0; i++) wb(ttyptr + i, rx.pop_front()); rxcount = rx.size(); end
        default: ;
      endcase
      8'h10: ttyptr = v;
      8'h14: ttylen = v;
      default: ;
    endcase
    else if (x[31:12] == 20'hFF009) begin if (x[7:0] == 4) begin $display("\nCONTROL %0d", v); over = 1; end end
    else if (x[31:9] == 23'(32'hFF010000 >> 9)) case (x[8:0])
      9'h014: fsel = v;
      9'h028: qpage = v;
      9'h03C: qalign = v;
      9'h040: begin qpfn = v; lastavail = 0; end
      9'h050: begin
        automatic logic [31:0] av = qpfn * qpage + 16*QN;
        while (lastavail != rh(av + 2)) begin
          dones.push_back((dones.size() != 0 ? dones[$] : cyc) + longint'(dlat));
          request(rh(av + 4 + 2 * (lastavail % QN))); lastavail++;
        end
      end
      9'h064: isr = isr & ~v;
      9'h070: begin status = v; if (v == 0) begin qpfn = 0; isr = 0; lastavail = 0; end end
      default: ;
    endcase
  endfunction

  // ---- bus
  logic busy = 0, b_rw; logic [31:0] b_a; logic [1:0] b_siz, b_tt; int beat = 0, waits = 0; logic over = 0;
  wire [31:0] ba = {b_a[31:4], b_siz == 3 ? 2'(b_a[3:2] + 2'(beat)) : b_a[3:2], b_a[1:0]};
  wire last = b_siz != 3 || beat == 3;
  int transfers = 0; longint buserr = 0;
  task automatic answer(logic [31:0] x);
    if (b_tt == 3) begin ta_n <= 0; avec_n <= 0; end
    else if (inram(x)) begin ta_n <= 0; din <= mem[x[31:2]]; end
    else if (x >= 32'hFF000000) begin ta_n <= 0; tci_n <= 0; if (b_rw) din <= devread(x); end
    else begin tea_n <= 0; buserr++; $display("\nBUS ERROR %h rw=%0d tm=%0d", x, b_rw, tm); end
  endtask
  int ipl;
  always @(posedge clk) begin
    cyc <= cyc + 1; if (busy) busclocks <= busclocks + 1;
    if (retire && rinfo[5]) retired <= retired + 1;
    if (pcs != 0 && cyc % pcstep == 0) $fwrite(pcs, "%h\n", pc);
    if (rst_n) begin
      ta_n <= 1; tea_n <= 1; avec_n <= 1; tci_n <= 1;
      if (busy) begin
        if (!ta_n) begin
          if (!b_rw) begin
            if (inram(ba)) case (b_siz)
              1: wb(ba, dout[31 - 8*ba[1:0] -: 8]);
              2: wh(ba, ba[1] ? dout[15:0] : dout[31:16]);
              default: mem[ba[31:2]] = dout;
            endcase else devwrite(ba, dout);
          end
          if (last) busy <= 0; else begin beat <= beat + 1; waits <= blat; if (blat <= 1) answer({b_a[31:4], 2'(b_a[3:2] + 2'(beat) + 2'd1), 2'b0}); end
        end else if (!tea_n) busy <= 0;
        else if (waits <= 1) answer(ba); else waits <= waits - 1;
      end
      if (l2 != 0) begin if (!ts_n) transfers <= transfers + 1; end
      else if (!ts_n && (!busy || (!ta_n && last) || !tea_n)) begin
        busy <= 1; b_a <= a; b_rw <= rw_n; b_siz <= siz; b_tt <= tt; beat <= 0; waits <= inram(a) ? lat : 2; transfers <= transfers + 1;
      end
      for (int k = 0; k < 2; k++) if (running[k] && now + skew[k] >= alarm[k]) begin running[k] = 0; pend[k] = 1; end
      if (dones.size() != 0 && cyc >= dones[0] && l2_quiet) finish_one();
      ipl = 0;
      for (int i = 1; i <= 6; i++) if ((raw[i] & enable[i]) != 0) ipl = i;
      ipl_n <= ~3'(ipl);
      if (halted && cyc > 2000) begin $display("\nHALTED"); over = 1; end
      if (limit != 0 && now >= limit * 1000000) begin $display("\nTIMEOUT"); over = 1; end
    end
  end

  string line = "", seen = "", file, cmd, arg, l; int times, script, r, c, at; logic ok = 0;
  function automatic int find(string h, string n);
    for (int i = 0; i + n.len() <= h.len(); i++) if (h.substr(i, i + n.len() - 1) == n) return i;
    return -1;
  endfunction
  initial begin
    if (!$value$plusargs("mem=%s", file)) $fatal(1, "no memory image");
    r = $fopen(file, "rb"); if (r == 0) $fatal(1, "cannot open %s", file); c = $fread(mem, r); $fclose(r);
    if (!$value$plusargs("disk=%s", file)) $fatal(1, "no disk");
    disk = $fopen(file, "r+b"); if (disk == 0) $fatal(1, "cannot open %s", file);
    void'($fseek(disk, 0, 2)); sectors = longint'($ftell(disk)) / 512;
    if (!$value$plusargs("times=%s", file)) file = "/dev/null"; times = $fopen(file, "w");
    void'($value$plusargs("lat=%d", lat)); void'($value$plusargs("l2=%d", l2)); void'($value$plusargs("burst=%d", blat)); void'($value$plusargs("disklat=%d", dlat));
    void'($value$plusargs("disksect=%d", dsect)); void'($value$plusargs("limit=%d", limit));
    for (int k = 0; k < 2; k++) begin skew[k] = 64'd1798675200 * 64'd1000000000; running[k] = 0; pend[k] = 0; ien[k] = 0; ahi[k] = 0; thi[k] = 0; end
    for (int i = 1; i <= 6; i++) enable[i] = 0;
    if ($value$plusargs("pcs=%s", pcfile)) pcs = $fopen(pcfile, "w"); void'($value$plusargs("pcstep=%d", pcstep));
    repeat (20) @(posedge clk); rst_n <= 1;
    if ($value$plusargs("script=%s", file)) begin
      script = $fopen(file, "r");
      while (!over && $fgets(l, script) != 0) begin
        l = l.substr(0, l.len() - 2); at = find(l, " ");
        cmd = at < 0 ? l : l.substr(0, at - 1); arg = at < 0 || at + 1 >= l.len() ? "" : l.substr(at + 1, l.len() - 1);
        if (cmd == "expect") begin
          while (!over && find(seen, arg) < 0) repeat (500) @(posedge clk);
          if (!over) begin at = find(seen, arg) + arg.len(); seen = at >= seen.len() ? "" : seen.substr(at, seen.len() - 1); end
        end else if (cmd == "send") begin
          repeat (25000) @(posedge clk);
          foreach (arg[i]) begin rx.push_back(arg[i]); end rx.push_back(13); rxcount = rx.size();
        end else if (cmd == "pause") repeat (arg.atoi() * 25000) @(posedge clk);
        else if (cmd == "mark") begin
          $fwrite(times, "@@ %s: %0.3f s, +%0d clocks, +%0d instructions\n", arg, now / 1e9, cyc - mark, retired - markret); $fflush(times);
          mark = cyc; markret = retired;
        end
      end
      ok = !over;
    end else while (!over) repeat (1000) @(posedge clk);
    $fwrite(times, "%0.3f %s\n", now / 1e9, line);
    $display("\n%s %0.2f simulated seconds, %0d clocks, %0d instructions, %0d transfers, bus busy %0d, %0d disk requests, %0d sectors, %0d bus errors",
      ok ? "PASS" : "FAIL", now / 1e9, cyc, retired, transfers, busclocks, nreq, nsect, buserr);
    if (l2 != 0) $display("L2: %0d lines fetched, %0d stored", fetches, stores);
    $fclose(times); $fclose(disk); $finish;
  end
endmodule
