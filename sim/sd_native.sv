// SD card on the native bus, after the SD Physical Layer Simplified Specification. Faults on request. For sim/tb_sd_host.sv
// +strict (set by the bench): NetBSD's probing is answered like a real card: silence for CMD1, 5, 52, other addresses and a second CMD2, ACMD41 without voltages.
// Beyond a real card: any block length set by CMD16 works for reads and writes, at byte address argument * length.
`timescale 1ns/1ps
module sd_native #(parameter int SIZE = 131072, CSIZE = 256) (input logic sclk, cmd, input logic [3:0] dat, output logic cmd_o, cmd_oe, output logic [3:0] dat_o, dat_oe);
  localparam bit LARGE = SIZE > 1 << 24;            // more bytes than Verilator allows elements: then 32-bit words, first byte on the left
  logic [7:0] mem [LARGE ? 1 : SIZE]; logic [31:0] words [LARGE ? SIZE / 4 : 1];
  function automatic logic [7:0] peek(int i); return LARGE ? words[i / 4][31 - 8 * (i % 4) -: 8] : mem[i]; endfunction
  function automatic void write(int i, logic [7:0] v); if (LARGE) words[i / 4][31 - 8 * (i % 4) -: 8] = v; else mem[i] = v; endfunction
  logic [7:0] rep [64];                             // answers to register reads
  int blen = 512, tlen = 512; logic wide = 0, app = 0, ready = 0; int acmd41 = 0, commands = 0, last_idx = -1; logic [31:0] last_arg;
  // blen: set by CMD16, tlen: of the running read; reading a register does not change blen
  // faults; at: number of the block they hit
  int f_silent = 0, f_rcrc = 0, f_ridx = 0, f_rend = 0, f_rtrans = 0, at = -1, f_line = 0, f_bit = 0; logic f_dcrc = 0, f_dend = 0, f_dsilent = 0, f_nostat = 0, f_busy = 0; logic [2:0] f_stat = 3'b010; logic release_busy = 0;
  int f_times = 1 << 30; logic f_dead = 0, f_notready = 0, old = 0;   // faults of data: how often; no card; never ready; a card with byte addresses
  logic tx = 0, rx = 0, multi = 0, stop = 0, from_rep = 0, answered = 0; int start = 0, sent = 0, taken = 0;
  initial begin cmd_o = 1; cmd_oe = 0; dat_o = 15; dat_oe = 0; end

  // clock and input timing at the default speed
  realtime rise = 0, fall = 0, tc = 0, td = 0; int clocks = 0;
  always @(posedge sclk) begin
    if ($realtime - fall < 10) $fatal(1, "SD clock low for %0t", $realtime - fall); if (rise > 0 && $realtime - rise < 40 - 0.01) $fatal(1, "SD clock too fast");
    rise = $realtime; clocks++; if (rise - tc < 5 || rise - td < 5) $fatal(1, "setup time");
  end
  always @(negedge sclk) begin fall = $realtime; if (fall - rise < 10) $fatal(1, "SD clock high for %0t", fall - rise); end
  always @(cmd) begin tc = $realtime; if (rise > 0 && tc - rise < 5) $fatal(1, "command hold time"); end
  always @(dat) begin td = $realtime; if (rise > 0 && td - rise < 5) $fatal(1, "data hold time"); end
  function automatic real late(); return real'($urandom_range(140)) / 10; endfunction

  function automatic logic [6:0] crc7(logic [135:0] v, int bits);
    logic [6:0] c; logic x; c = 0; for (int i = bits - 1; i >= 0; i--) begin x = v[i] ^ c[6]; c = c << 1; if (x) c ^= 7'h09; end return c;
  endfunction
  function automatic logic [15:0] crc16(logic [15:0] c, logic b); return (c << 1) ^ (c[15] ^ b ? 16'h1021 : 16'h0); endfunction

  task automatic put(logic b); @(negedge sclk); #(late()) cmd_o = b; cmd_oe = 1; endtask
  task automatic respond(logic [135:0] v, int bits);
    if (f_silent != 0) begin f_silent = 0; return; end
    repeat ($urandom_range(3) == 0 ? $urandom_range(60, 1) : $urandom_range(6, 1)) @(posedge sclk);
    if (f_rtrans != 0) v[bits-2] = 1; if (f_ridx != 0) v[bits-8] = !v[bits-8]; if (f_ridx != 0) v[7:1] = crc7(v >> 8, 40); if (f_rtrans != 0) v[7:1] = crc7(v >> 8, 40);
    if (f_rcrc != 0) v[f_rcrc] = !v[f_rcrc]; if (f_rend != 0) v[0] = 0; f_rcrc = 0; f_ridx = 0; f_rend = 0; f_rtrans = 0;
    for (int i = bits - 1; i >= 0; i--) put(v[i]);
    @(negedge sclk); #(late()) cmd_oe = 0;
  endtask
  task automatic r1(logic [5:0] idx, logic [31:0] v, logic [7:0] tail = 8'h00);
    automatic logic [47:0] r = {2'b00, idx, v, 8'h01}; r[7:1] = crc7(r[47:8], 40); if (tail != 0) r[7:0] = tail; respond(r, 48);
  endtask
  task automatic r2(logic [119:0] v); automatic logic [135:0] r = {8'h3F, v, 8'h01}; r[7:1] = crc7(v, 120); respond(r, 136); endtask
  task automatic r1b_busy(int k);
    automatic int left = k;
    @(negedge sclk); #(late()) dat_o[0] = 0; dat_oe[0] = 1;
    if (f_busy) begin while (!release_busy) #100; f_busy = 0; release_busy = 0; @(negedge sclk); #(late()); end else repeat (left) @(negedge sclk);
    #(late()) dat_o[0] = 1; @(negedge sclk); #1 dat_oe = 0;
  endtask

  logic strict = 0, known = 0; localparam logic [119:0] CID = 120'h03534453_4C303847_80123456_78012E, CSD = {56'h400E00325B5900, 2'b0, 22'd0, 40'h7F800A4040};
  int csize = CSIZE;                                // capacity: csize + 1 times 512 KiB
  logic [47:0] f; int quiet = 100, i0;
  initial forever begin                             // commands
    @(posedge sclk); quiet++;
    if (!cmd && !cmd_oe && !f_dead) begin
      if (quiet < 8) $fatal(1, "command %0d clocks after the last", quiet);
      f = 0; for (int i = 46; i >= 0; i--) begin @(posedge sclk); f[i] = cmd; end
      if (!f[46] || !f[0] || f[7:1] != crc7(f[47:8], 40)) $fatal(1, "bad command %h", f);
      commands++; last_idx = f[45:40]; last_arg = f[39:8]; i0 = last_idx; quiet = 0;
      if (app) begin
        app = 0; case (i0)
          6: begin wide = last_arg[1]; r1(6, 32'h920); end
          23: r1(23, 32'h920);                      // blocks to erase before writing: only a hint
          55: begin app = 1; r1(55, 32'h120); end           // repeated after a lost response: CMD55 again
          41: if (strict && last_arg[23:0] == 0) r1(63, {2'b0, 30'h00FF8000}, 8'hFF); else begin acmd41++; ready = acmd41 > 2 && !f_notready; if (last_arg[30] && old || !last_arg[30] && !old) $fatal(1, "ACMD41 %h", last_arg); r1(63, {ready, !old, 30'h00FF8000}, 8'hFF); end
          13, 51: begin tlen = i0 == 13 ? 64 : 8; from_rep = 1; multi = 0; stop = 0; sent = 0; tx = 1; r1(6'(i0), 32'h920); end
          default: $fatal(1, "ACMD%0d", i0);
        endcase
      end else case (i0)
        0: begin known = 0; wide = 0; ready = 0; acmd41 = 0; blen = 512; end
        2: begin if (!strict || !known) r2(CID); known = 1; end
        3: r1(3, 32'hB3680500);
        6: begin tlen = 64; from_rep = 1; multi = 0; stop = 0; sent = 0; tx = 1; r1(6, 32'h900); end
        1, 5, 52: if (!strict) $fatal(1, "CMD%0d", i0);
        7: if (!strict || last_arg[31:16] == 16'hB368) begin r1(7, 32'h700); fork r1b_busy($urandom_range(40)); join_none end
        8: if (!old) r1(8, last_arg);
        9: r2(CSD | 120'(csize) << 40);
        12: begin stop = 1; repeat (3) @(posedge sclk); r1(12, 32'hB00); fork r1b_busy($urandom_range(40)); join_none end
        13: r1(13, 32'h900);
        16: begin blen = last_arg; r1(16, 32'h900); end
        17, 18: begin from_rep = 0; tlen = blen; start = old ? last_arg : last_arg * blen; multi = i0 == 18; stop = 0; sent = 0; tx = 1; r1(6'(i0), 32'h900); end
        24, 25: begin start = old ? last_arg : last_arg * blen; multi = i0 == 25; stop = 0; taken = 0; answered = 0; rx = 1; r1(6'(i0), 32'h900); answered = 1; end
        55: begin app = 1; r1(55, 32'h120); end
        default: $fatal(1, "CMD%0d", i0);
      endcase
    end
  end

  task automatic putd(logic [3:0] v); @(negedge sclk); #(late()) if (!stop) begin dat_o = wide ? v : {3'b111, v[0]}; dat_oe = wide ? 4'hF : 4'h1; end endtask
  initial forever begin                             // data to the host
    logic [15:0] c[4]; logic [7:0] b; logic [3:0] v; int bits;
    @(posedge sclk); if (tx) begin
      tx = 0;
      do begin
        repeat ($urandom_range(3) == 0 ? $urandom_range(300, 1) : $urandom_range(8, 1)) if (!stop) @(posedge sclk);
        if (f_dsilent && sent == at) begin f_dsilent = 0; while (!stop && !tx) @(posedge sclk); break; end
        for (int i = 0; i < 4; i++) c[i] = 0; bits = 0; putd(0);
        for (int k = 0; k < tlen && !stop; k++) begin
          b = from_rep ? rep[k] : peek((start + sent * tlen + k) % SIZE);
          for (int j = 0; j < (wide ? 2 : 8) && !stop; j++) begin
            v = wide ? (j == 0 ? b[7:4] : b[3:0]) : {3'b111, b[7-j]};
            for (int i = 0; i < 4; i++) c[i] = crc16(c[i], v[i]);
            if (f_dcrc && sent == at && bits == f_bit) v[wide ? f_line : 0] ^= 1; bits++; putd(v);
          end
        end
        for (int i = 15; i >= 0 && !stop; i--) begin
          v = {c[3][i], c[2][i], c[1][i], c[0][i]}; if (f_dcrc && sent == at && bits == f_bit) v[wide ? f_line : 0] ^= 1; bits++; putd(v);
        end
        v = 15; if (f_dend && sent == at) v[wide ? f_line : 0] = 0; if (!stop) putd(v);
        @(negedge sclk); #(late()) dat_oe = 0; if (f_dcrc && sent == at) begin f_times--; if (f_times == 0) f_dcrc = 0; end sent++;
      end while (multi && !stop);
    end
  end

  initial forever begin                             // data from the host
    logic [7:0] buff[512]; logic [15:0] c[4]; logic good; int gap; logic [2:0] st;
    @(posedge sclk); if (rx) begin
      rx = 0; gap = 0;
      do begin
        while (dat[0] && !stop) begin @(posedge sclk); gap = answered && !cmd_oe ? gap + 1 : 0; end if (stop) break;
        if (gap < 2) $fatal(1, "write data %0d clocks after the response or busy", gap);
        if (dat != (wide ? 0 : 4'hE)) $fatal(1, "start bits %b", dat);
        for (int i = 0; i < 4; i++) c[i] = 0;
        for (int k = 0; k < blen && !stop; k++) for (int j = 0; j < (wide ? 2 : 8) && !stop; j++) begin
          @(posedge sclk); for (int i = 0; i < 4; i++) c[i] = crc16(c[i], dat[i]);
          if (!wide && dat[3:1] != 7) $fatal(1, "unused lines driven"); buff[k] = wide ? {buff[k][3:0], dat} : {buff[k][6:0], dat[0]};
        end
        for (int j = 0; j < 16 && !stop; j++) begin @(posedge sclk); for (int i = 0; i < 4; i++) c[i] = crc16(c[i], dat[i]); end
        if (stop) break; @(posedge sclk); good = c[0] == 0 && (!wide || c[1] == 0 && c[2] == 0 && c[3] == 0) && dat[0];
        st = good ? 3'b010 : 3'b101; if (taken == at && f_stat != 3'b010) begin st = f_stat; f_stat = 3'b010; end
        if (taken == at && f_nostat) begin f_nostat = 0; while (!stop) @(posedge sclk); break; end
        @(negedge sclk); for (int j = 0; j < 5; j++) begin @(negedge sclk); #(late()) dat_o[0] = j == 0 ? 0 : j == 4 ? 1 : st[3-j]; dat_oe = 1; end
        if (st == 3'b010) begin
          for (int k = 0; k < blen; k++) write((start + taken * blen + k) % SIZE, buff[k]);
          if (f_busy && taken == at) begin @(negedge sclk); #(late()) dat_o[0] = 0; while (!release_busy) #100; f_busy = 0; release_busy = 0; @(negedge sclk); #(late()); end
          else if ($urandom_range(3) != 0) begin @(negedge sclk); #(late()) dat_o[0] = 0; repeat ($urandom_range(5) == 0 ? $urandom_range(400) : $urandom_range(10)) @(negedge sclk); #(late()); end
          dat_o[0] = 1; taken++;
        end
        @(negedge sclk); #(late()) dat_oe = 0; gap = 0;
        if (st != 3'b010) begin while (!stop && multi) @(posedge sclk); break; end
      end while (multi && !stop);
    end
  end
endmodule
