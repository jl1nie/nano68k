// Bus model and device for the AP68040 acceptance programs. Contract: docs/m0/ap68040-acceptance.md.
// Written from the MC68040 User's Manual, section 7.
`timescale 1ns/1ps
module tb_ap040;
  logic clk = 0, ben = 1, rst_n = 0;
  always #5 clk = !clk;
  int maxwait = 0, half = 0, seed = 1, param[4];
  longint limit = 400_000_000, cyc = 0;
  logic [31:0] mem[0:524287];                     // 2 MiB
  logic [31:0] a, dout, din;
  logic rw_n, ts_n, lock_n, locke_n, d_oe, halted;
  logic [1:0] siz, tt; logic [2:0] tm;
  logic ta_n = 1, tea_n = 1, tci_n = 1, tbi_n = 1, avec_n = 1;
  logic [2:0] ipl_n = 7;
  logic [31:0] unused_pc;

`ifdef AP040_NETLIST
  // check-netlist040.sh: the netlist drives the bus, and the RTL beside it must show the same on every clock.
`include "netlist_dut.svh"
`else
  ap68040 cpu(.clk, .bclk_en(ben), .rsti_n(rst_n), .a_i('1), .ts_n_i(1'b1), .rw_n_i(1'b1), .siz_i('0), .tt_i('0), .sc('0),
    .d_i(din), .ta_n, .tea_n, .tci_n, .tbi_n, .ipl_n, .avec_n, .bg_n(1'b0), .bb_n_i(1'b1), .cdis_n(1'b1), .mdis_n(1'b1),
    .a_o(a), .a_oe(), .mi_n(), .ta_n_o(), .ta_oe(), .d_o(dout), .d_oe, .rw_n, .siz, .tt, .tm, .tln(), .upa(), .ciout_n(),
    .lock_n, .locke_n, .ts_n, .tip_n(), .br_n(), .bb_n_o(), .bb_oe(), .rsto_n(), .ipend_n(), .pst(), .dbg_pc(unused_pc),
    .dbg_retire(), .dbg_rinfo(), .dbg_xgo(), .dbg_xvec(), .dbg_xpc(), .dbg_hfgo(), .dbg_hfld(), .dbg_hfa(), .dbg_hff(),
    .dbg_hfpc(), .dbg_ev(), .dbg_evpc(), .dbg_halted(halted));

`endif

  logic busy = 0, b_rw, b_lock; logic [31:0] b_a; logic [1:0] b_siz, b_tt; logic [2:0] b_tm;
  int beat, waits, devreads = 0, bursts = 0, locked = 0, teas = 0, protocol = 0, irqs = 0, irqwait = 0, order = 0;
  logic [31:0] behind = 0;
  logic irqon = 0, irqreq = 0, done = 0;
  wire [31:0] ba = {b_a[31:4], b_siz == 3 ? 2'(b_a[3:2] + 2'(beat)) : b_a[3:2], b_a[1:0]};
  wire last = b_siz != 3 || beat == 3;

  function automatic void bad(string why);
    if (protocol < 20) $display("PROTOCOL %s at %0d: a=%h siz=%0d tt=%0d tm=%0d rw=%0d", why, cyc, b_a, b_siz, b_tt, b_tm, b_rw);
    protocol++;
  endfunction
  function automatic logic [3:0] lanes();
    case (b_siz)
      1: return 4'b1000 >> b_a[1:0];
      2: begin if (b_a[0]) bad("odd word"); return b_a[1] ? 4'b0011 : 4'b1100; end
      default: begin if (b_siz == 0 && b_a[1:0] != 0) bad("odd long"); return 4'b1111; end
    endcase
  endfunction
  function automatic logic exists(logic [31:0] x); return x < 32'h200000 || x[31:12] == 20'h00F00; endfunction
  function automatic logic [31:0] value(logic [31:0] x);
    if (x < 32'h200000) return mem[x[20:2]];
    return x[11:2] == 10'h200 ? devreads : 32'h5A5A1234;
  endfunction
  function automatic int draw(); return maxwait == 0 ? 0 : $urandom_range(maxwait); endfunction

  always @(posedge clk) begin
    cyc <= cyc + 1;
    ben <= half != 0 ? !ben : 1'b1;
    if (rst_n && ben) begin
      ta_n <= 1; tea_n <= 1; avec_n <= 1; tci_n <= 1;
      if (irqon && !irqreq) begin
        if (irqwait == 0) begin irqreq <= 1; irqwait <= $urandom_range(400, 20); end else irqwait <= irqwait - 1;
      end
      if (busy) begin
        if (a !== b_a && ts_n) bad("address moved");
        if (ts_n && (rw_n !== b_rw || siz !== b_siz || tt !== b_tt || tm !== b_tm)) bad("attributes moved");
        if (!ts_n && ta_n && tea_n) bad("start inside a transfer");
        if (!ta_n) begin                                             // this edge ends the beat
          if (!b_rw) begin
            automatic logic [3:0] l = lanes();
            if (!d_oe) bad("write data not driven");
            if (ba < 32'h200000) begin
              for (int i = 0; i < 4; i++) if (l[3-i]) mem[ba[20:2]][31-8*i -: 8] <= dout[31-8*i -: 8];
            end else case (ba[11:2])
              10'h201: begin irqon <= dout[0]; if (!dout[0]) irqreq <= 0; end
              10'h202: begin irqreq <= 0; irqs <= irqs + 1; end
              10'h203: done <= 1;
              10'h204: behind <= dout;
              10'h205: mem[behind[20:2]] <= dout;                    // memory changes behind the caches
              10'h040: begin if (dout != order + 1) bad("device write out of order"); order <= order + 1; end
              default: ;
            endcase
          end else if (b_tt != 3 && ba[31:12] == 20'h00F00 && ba[11:2] == 0) devreads <= devreads + 1;
          if (last) busy <= 0; else beat <= beat + 1;
          waits <= draw();
        end else if (!tea_n) busy <= 0;
      end
      if (!ts_n && (!busy || (!ta_n && last) || !tea_n)) begin       // a new transfer
        automatic int w = draw();
        busy <= 1; b_a <= a; b_rw <= rw_n; b_siz <= siz; b_tt <= tt; b_tm <= tm; beat <= 0; b_lock <= !lock_n;
        if (siz == 3) bursts <= bursts + 1;
        if (!lock_n) locked <= locked + 1;
        waits <= w;
        if (w == 0) answer(a, rw_n, tt);
      end else if (busy && tea_n && !(!ta_n && last)) begin
        if (!ta_n) begin
          if (maxwait == 0) answer({b_a[31:4], 2'(b_a[3:2] + 2'(beat) + 2'd1), 2'b0}, b_rw, b_tt);
        end else if (waits <= 1) answer(ba, b_rw, b_tt);
        else waits <= waits - 1;
      end
    end
    ipl_n <= irqreq ? 3'd3 : 3'd7;                                   // level 4, inverted
  end
  task automatic answer(logic [31:0] x, logic rd, logic [1:0] t);
    if (t == 3) begin ta_n <= 0; avec_n <= 0; end
    else if (!exists(x) || (rd && x[31:2] == 30'h1FE008 >> 2)) begin tea_n <= 0; teas <= teas + 1; end
    else begin ta_n <= 0; if (rd) din <= value(x); tci_n <= x < 32'h200000; end
  endtask

  string prog, dump; logic [31:0] p; int f;
  initial begin
    for (int i = 0; i < 524288; i++) mem[i] = 0;
    if (!$value$plusargs("prog=%s", prog)) $fatal(1, "no program");
    $readmemh(prog, mem);
    void'($value$plusargs("wait=%d", maxwait)); void'($value$plusargs("half=%d", half));
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("limit=%d", limit));
    void'($urandom(seed));
    if ($value$plusargs("first=%h", p)) mem['h7F00/4] = p;
    if ($value$plusargs("last=%h", p)) mem['h7F04/4] = p;
    if ($value$plusargs("mode=%h", p)) mem['h7F08/4] = p;
    if ($value$plusargs("irq=%h", p)) mem['h7F0C/4] = p;
    if ($value$plusargs("sr=%h", p)) mem['h7F10/4] = p;
    repeat (20) @(posedge clk); rst_n <= 1;
    while (!done && cyc < limit && !(halted && cyc > 2000)) @(posedge clk);
    $display("END done=%0d halted=%0d clocks=%0d bursts=%0d locked=%0d tea=%0d irq=%0d devreads=%0d ordered=%0d protocol=%0d pc=%h",
      done, halted, cyc, bursts, locked, teas, irqs, devreads, order, protocol, unused_pc);
    if ($value$plusargs("dump=%s", dump)) begin
      f = $fopen(dump, "wb");
      for (int i = 0; i < 524288; i++) $fwrite(f, "%u", {mem[i][7:0], mem[i][15:8], mem[i][23:16], mem[i][31:24]});
      $fclose(f);
    end
`ifdef AP040_NETLIST
    $display("LOCKSTEP clocks=%0d differing=%0d first=%0d", compared, differing, first_diff);
`endif
    $finish;
  end
endmodule
