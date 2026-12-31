// SD card controller of the 138K: native bus, 1 or 4 data lines, scatter/gather DMA. Contract: docs/system/m138k-devices.md
module sd_host #(parameter logic [31:0] RAM_BYTES = 32'h0800_0000) (
  input  logic        clk, rst_n, dev_reset,        // dev_reset: the CPU's RESET instruction
  input  logic        sel, we,                      // sel: an access to this device, held until ack or err
  input  logic [11:0] addr,
  input  logic [3:0]  be,
  input  logic [31:0] wdata,
  output logic        ack, err,
  output logic [31:0] rdata,
  output logic        irq, idle,
  // DMA, the protocol of the L2 port
  output logic        dma_valid, dma_write, dma_burst,
  input  logic        dma_ready, dma_ack,
  output logic [26:2] dma_addr,
  output logic [31:0] dma_wdata,
  output logic [3:0]  dma_be,
  input  logic [31:0] dma_rdata,
  // card; pull-ups on command and data
  output logic        sd_clk, sd_cmd_o, sd_cmd_oe,
  input  logic        sd_cmd_i,
  output logic [3:0]  sd_dat_o, sd_dat_oe,
  input  logic [3:0]  sd_dat_i
);
  function automatic logic [6:0] crc7(input logic [6:0] c, input logic b);
    return {c[5:3], c[2] ^ c[6] ^ b, c[1:0], c[6] ^ b};
  endfunction
  function automatic logic [15:0] crc16(input logic [15:0] c, input logic b);
    logic x; x = c[15] ^ b; return {c[14:12], c[11] ^ x, c[10:5], c[4] ^ x, c[3:0], x};
  endfunction

  // ---- registers
  logic wide, ie, on; logic [7:0] n; logic [31:0] arg, tmo; logic [12:0] cmd; logic [15:0] blen, bcount, blocks;
  logic busy, done, no_resp, bad_resp, timeout, bad_data, bad_seg, killed, clean, refused;   // refused: no or a bad response, so no data
  logic [135:0] resp;
  wire has_resp = cmd[6], long_resp = cmd[7], want_crc = cmd[8], want_idx = cmd[9], want_busy = cmd[10], has_data = cmd[11], to_ram = cmd[12];
  wire first = sel && !ack && !err, bad = be != 4'hF, go = first && !bad, wr = go && we, seg_page = addr[11:8] == 1;
  logic [31:0] seg_mem [0:63], seg_q; logic [5:0] seg_ra; logic seg_sel; logic [31:0] rreg;
  always_ff @(posedge clk) begin if (wr && seg_page && !busy) seg_mem[addr[7:2]] <= wdata; seg_q <= seg_mem[seg_ra]; end
  assign rdata = seg_sel ? seg_q : rreg;
  assign idle = !busy;

  // ---- SD clock. Lines are sampled as it rises; the engines move one CPU clock later, so outputs hold for at least a CPU clock.
  logic [7:0] cnt; logic tick, hold, cin; logic [3:0] din;
  always_ff @(posedge clk) begin
    cin <= sd_cmd_i; din <= sd_dat_i; tick <= 0;
    if (cnt != 0) cnt <= cnt - 1'b1;
    else if (sd_clk) begin sd_clk <= 0; cnt <= n; end
    else if ((on || busy) && !hold) begin sd_clk <= 1; tick <= 1; cnt <= n; end
    if (!rst_n) begin sd_clk <= 0; cnt <= 0; tick <= 0; end
  end

  // ---- buffer of eight words between card and DMA
  logic [31:0] fifo [0:7]; logic [3:0] wp, rp; logic push, pop; logic [31:0] push_d;
  wire [3:0] avail = wp - rp;
  wire [31:0] fifo_q = fifo[rp[2:0]];
  always_ff @(posedge clk) if (push) fifo[wp[2:0]] <= push_d;

  // ---- segments and DMA
  typedef enum logic [2:0] {M_IDLE, M_TOTAL, M_ADDR, M_LEN, M_TEST, M_RUN} main_t; main_t m;
  typedef enum logic [1:0] {A_IDLE, A_REQ, A_BEATS} dma_t; dma_t d;
  logic checking, loaded, len8, len64, sizes_ok; logic [5:0] idx; logic [31:0] seg_a; logic [16:0] left; logic [14:0] words, dleft; logic [1:0] beats;
  assign seg_ra = m == M_IDLE || !busy ? addr[7:2] : {idx[4:0], m == M_LEN};
  assign sizes_ok = (blen == 8 || blen == 64 || blen == 512) && bcount != 0 && bcount <= 128;
  wire seg_ok = seg_a[3:0] == 0 && seg_q != 0 && seg_q[2:0] == 0 && seg_q <= {15'd0, left} && (seg_q[3:0] == 0 || seg_q[16:0] == left)
    && {1'b0, seg_a} + {1'b0, seg_q} <= {1'b0, RAM_BYTES};
  assign dma_write = to_ram;
  assign dma_wdata = fifo_q;
  assign dma_be = 4'hF;

  // ---- command and data engines, one step per SD clock
  typedef enum logic [3:0] {C_OFF, C_SEND, C_RELEASE, C_WAIT, C_RECV, C_GAP, C_BUSY, C_TAIL, C_END} cs_t; cs_t cs;
  typedef enum logic [3:0] {D_OFF, D_RWAIT, D_RDATA, D_RCRC, D_REND, D_WGAP, D_WSTART, D_WDATA, D_WCRC, D_WEND, D_WREL, D_WSTAT, D_WBITS, D_WTURN, D_WBUSY, D_END} ds_t; ds_t ds;
  logic [39:0] csh; logic [6:0] ccrc; logic [7:0] cbit; logic [31:0] ctime, dtime; logic [3:0] tail;
  logic [31:0] dsh; logic [4:0] dbit; logic [6:0] dword; logic [15:0] crc [0:3]; logic [2:0] wst;
  wire [6:0] last_word = len8 ? 7'd1 : len64 ? 7'd15 : 7'd127;
  wire [4:0] last_bit = wide ? 5'd7 : 5'd31;
  wire word_end = dbit == last_bit;
  wire more = blocks + 1'b1 != bcount;
  wire [31:0] out_word = dbit == 0 ? fifo_q : dsh, in_word = wide ? {dsh[27:0], din} : {dsh[30:0], din[0]};
  wire [3:0] out_bits = wide ? out_word[31:28] : {3'b111, out_word[31]};
  logic crc_ok; assign crc_ok = crc[0] == 0 && (!wide || (crc[1] == 0 && crc[2] == 0 && crc[3] == 0));
  // The clock stops while the buffer is full or empty.
  assign hold = !killed && ((ds == D_RDATA && avail == 8) || ((ds == D_WSTART || (ds == D_WDATA && dbit == 0)) && avail == 0));
  wire card_push = tick && ds == D_RDATA && word_end;
  wire card_pop = tick && ds == D_WDATA && dbit == 0;
  assign push = to_ram ? card_push && avail != 8 : dma_ack && d == A_BEATS;
  assign pop = to_ram ? dma_ack && d == A_BEATS : card_pop;
  assign push_d = to_ram ? in_word : dma_rdata;
  wire flush = to_ram && ds == D_END;
  wire finished = m == M_RUN && cs == C_END && d == A_IDLE && (!to_ram || avail == 0);

  always_ff @(posedge clk) begin
    // ---- CPU
    ack <= go; err <= first && bad; seg_sel <= seg_page; rreg <= 0;
    case (addr[11:2])
      0: rreg <= {16'd0, n, 5'd0, on, ie, wide};
      1: rreg <= arg;
      3: rreg <= {25'd0, bad_seg, bad_data, timeout, bad_resp, no_resp, done, busy};
      4: rreg <= resp[39:8];
      5: rreg <= long_resp ? resp[71:40] : 32'd0;
      6: rreg <= long_resp ? resp[103:72] : 32'd0;
      7: rreg <= long_resp ? {8'd0, resp[127:104]} : 32'd0;
      8: rreg <= {blen, bcount};
      9: rreg <= tmo;
      10: rreg <= {16'd0, blocks};
      default: ;
    endcase
    irq <= ie && done;
    if (wr && addr[11:2] == 3) begin
      if (wdata[1]) done <= 0; if (wdata[2]) no_resp <= 0; if (wdata[3]) bad_resp <= 0;
      if (wdata[4]) timeout <= 0; if (wdata[5]) bad_data <= 0; if (wdata[6]) bad_seg <= 0;
    end
    if (wr && addr[11:2] == 11 && busy) killed <= 1;
    if (wr && !busy) case (addr[11:2])
      0: begin wide <= wdata[0]; ie <= wdata[1]; on <= wdata[2]; n <= wdata[15:8]; end
      1: arg <= wdata;
      2: begin
        cmd <= wdata[12:0]; busy <= 1; killed <= 0; refused <= 0; blocks <= 0; resp <= 0; m <= M_TOTAL; cs <= C_OFF;
        {done, no_resp, bad_resp, timeout, bad_data, bad_seg} <= 0;
      end
      8: {blen, bcount} <= wdata;
      9: tmo <= wdata;
      default: ;
    endcase

    // ---- segments: all are checked before the command is sent, then used in order
    if (push) wp <= wp + 1'b1;
    if (pop) rp <= rp + 1'b1;
    case (m)
      M_IDLE: begin wp <= 0; rp <= 0; loaded <= 0; idx <= 0; checking <= 1; cbit <= 0; ccrc <= 0; tail <= 0; ds <= D_OFF; end
      M_TOTAL: begin
        csh <= {2'b01, cmd[5:0], arg}; len8 <= blen == 8; len64 <= blen == 64; left <= blen == 8 ? {6'd0, bcount[7:0], 3'd0} : blen == 64 ? {3'd0, bcount[7:0], 6'd0} : {bcount[7:0], 9'd0};
        m <= M_ADDR;
        if (!has_data) begin cs <= C_SEND; m <= M_RUN; end
        else if (!sizes_ok) begin bad_seg <= 1; cs <= C_END; ds <= D_END; m <= M_RUN; end
      end
      M_ADDR: m <= M_LEN;
      M_LEN: begin seg_a <= seg_q; m <= M_TEST; end
      M_TEST: if (checking) begin
        left <= left - seg_q[16:0]; idx <= idx + 1'b1; m <= M_ADDR; dleft <= dleft + seg_q[16:2];
        if (!seg_ok || (seg_q[16:0] != left && idx == 31)) begin bad_seg <= 1; cs <= C_END; ds <= D_END; m <= M_RUN; end
        else if (killed) begin cs <= C_END; ds <= D_END; m <= M_RUN; end
        else if (seg_q[16:0] == left) begin checking <= 0; idx <= 0; cs <= C_SEND; end
      end else begin
        dma_addr <= seg_a[26:2]; words <= seg_q[16:2]; idx <= idx + 1'b1; loaded <= 1; m <= M_RUN;
      end
      default: ;
    endcase
    if (m == M_IDLE) dleft <= 0;

    case (d)
      A_IDLE: if (m == M_RUN && loaded && (to_ram || cs != C_END)) begin
        if (words == 0) begin loaded <= 0; if (dleft != 0) m <= M_ADDR; end
        else if (words >= 4 && (to_ram ? avail >= 4 : avail <= 4 && !killed && ds != D_END)) begin d <= A_REQ; dma_valid <= 1; dma_burst <= 1; beats <= 3; end
        else if (to_ram ? avail != 0 && (words < 4 || flush) : words < 4 && avail != 8 && !killed && ds != D_END) begin d <= A_REQ; dma_valid <= 1; dma_burst <= 0; beats <= 0; end
      end
      A_REQ: if (dma_ready) begin dma_valid <= 0; d <= A_BEATS; end
      A_BEATS: if (dma_ack) begin
        dma_addr <= dma_addr + 1'b1; words <= words - 1'b1; dleft <= dleft - 1'b1; beats <= beats - 1'b1;
        if (beats == 0) d <= A_IDLE;
      end
      default: d <= A_IDLE;
    endcase

    if (tick) begin
      // ---- command
      case (cs)
        C_SEND: begin
          sd_cmd_oe <= 1; cbit <= cbit + 1'b1;
          if (cbit < 40) begin sd_cmd_o <= csh[39]; ccrc <= crc7(ccrc, csh[39]); csh <= csh << 1; end
          else if (cbit < 47) begin sd_cmd_o <= ccrc[6]; ccrc <= ccrc << 1; end
          else begin sd_cmd_o <= 1; cs <= C_RELEASE; end
        end
        C_RELEASE: begin                            // the card has the end bit
          sd_cmd_oe <= 0; ctime <= 63; cs <= has_resp ? C_WAIT : C_TAIL;
          if (has_data) begin ds <= to_ram ? D_RWAIT : has_resp ? D_OFF : D_WGAP; dtime <= tmo; dbit <= 0; end
        end
        C_WAIT: begin
          ctime <= ctime - 1'b1; cbit <= 1; ccrc <= 0;
          if (!cin) cs <= C_RECV;
          else if (ctime == 0) begin no_resp <= 1; cs <= C_TAIL; refused <= 1; end
        end
        C_RECV: begin
          cbit <= cbit + 1'b1; resp <= {resp[134:0], cin};
          if (!long_resp || cbit >= 8) ccrc <= crc7(ccrc, cin);
          if (cbit == (long_resp ? 8'd135 : 8'd47)) begin
            ctime <= tmo; cs <= want_busy ? C_GAP : C_TAIL;
            if (!cin || (want_crc && ccrc != 0) || (!long_resp && resp[45]) || (want_idx && resp[44:39] != cmd[5:0])) begin
              bad_resp <= 1; cs <= C_TAIL; refused <= 1;
            end else if (has_data && !to_ram) begin ds <= D_WGAP; dbit <= 0; end
          end
        end
        C_GAP: begin tail <= tail + 1'b1; if (tail == 3) begin tail <= 0; cs <= C_BUSY; end end
        C_BUSY: begin
          ctime <= ctime - 1'b1;
          if (din[0] || killed) cs <= C_TAIL; else if (ctime == 0) begin timeout <= 1; cs <= C_TAIL; end
        end
        C_TAIL: if (ds == D_OFF || ds == D_END) begin tail <= tail + 1'b1; if (tail == 8) cs <= C_END; end   // eight clocks before the next command
        default: ;
      endcase

      // ---- data
      for (int i = 0; i < 4; i++)
        if (ds == D_RDATA || ds == D_RCRC) crc[i] <= crc16(crc[i], din[i]);
        else if (ds == D_WDATA) crc[i] <= crc16(crc[i], out_bits[i]);
        else if (ds == D_WCRC) crc[i] <= crc[i] << 1;
        else crc[i] <= 0;
      if ((killed || refused) && ds != D_OFF && ds != D_END) begin ds <= D_END; sd_dat_oe <= 0; end
      else case (ds)
        D_RWAIT: begin
          dtime <= dtime - 1'b1; dbit <= 0; dword <= 0;
          if (!din[0]) ds <= D_RDATA; else if (dtime == 0) begin timeout <= 1; ds <= D_END; end
        end
        D_RDATA: begin
          dsh <= in_word; dbit <= word_end ? 5'd0 : dbit + 1'b1;
          if (word_end) begin dword <= dword + 1'b1; if (dword == last_word) ds <= D_RCRC; end
        end
        D_RCRC: begin dbit <= dbit + 1'b1; if (dbit == 15) ds <= D_REND; end
        D_REND: begin
          dtime <= tmo; ds <= D_END;
          if (!crc_ok || !(wide ? &din : din[0])) bad_data <= 1;
          else begin blocks <= blocks + 1'b1; if (more) ds <= D_RWAIT; end
        end
        D_WGAP: begin dbit <= dbit + 1'b1; dword <= 0; if (dbit == 3) ds <= D_WSTART; end
        D_WSTART: begin sd_dat_o <= wide ? 4'b0000 : 4'b1110; sd_dat_oe <= wide ? 4'b1111 : 4'b0001; dbit <= 0; ds <= D_WDATA; end
        D_WDATA: begin
          sd_dat_o <= out_bits; dsh <= wide ? out_word << 4 : out_word << 1; dbit <= word_end ? 5'd0 : dbit + 1'b1;
          if (word_end) begin dword <= dword + 1'b1; if (dword == last_word) ds <= D_WCRC; end
        end
        D_WCRC: begin
          sd_dat_o <= {crc[3][15], crc[2][15], crc[1][15], crc[0][15]}; if (!wide) sd_dat_o[3:1] <= 3'b111;
          dbit <= dbit + 1'b1; if (dbit == 15) ds <= D_WEND;
        end
        D_WEND: begin sd_dat_o <= 4'hF; ds <= D_WREL; end
        D_WREL: begin sd_dat_oe <= 0; dtime <= tmo; ds <= D_WSTAT; end
        D_WSTAT: begin
          dtime <= dtime - 1'b1; dbit <= 0;
          if (!din[0]) ds <= D_WBITS; else if (dtime == 0) begin timeout <= 1; ds <= D_END; end
        end
        D_WBITS: begin
          wst <= {wst[1:0], din[0]}; dbit <= dbit + 1'b1;
          if (dbit == 3) begin dbit <= 0; dtime <= tmo; if ({wst, din[0]} == 4'b0101) ds <= D_WTURN; else begin bad_data <= 1; ds <= D_END; end end
        end
        D_WTURN: begin dbit <= dbit + 1'b1; if (dbit == 1) ds <= D_WBUSY; end
        D_WBUSY: begin
          dtime <= dtime - 1'b1; dbit <= 0;
          if (din[0]) begin blocks <= blocks + 1'b1; ds <= more ? D_WGAP : D_END; end
          else if (dtime == 0) begin timeout <= 1; ds <= D_END; end
        end
        default: ;
      endcase
    end

    if (finished) begin m <= M_IDLE; cs <= C_OFF; busy <= 0; done <= !clean; end
    // RESET lets a command and a DMA request end; the registers are cleared when nothing runs.
    if (dev_reset) begin ack <= 0; err <= 0; ie <= 0; irq <= 0; clean <= 1; if (busy) killed <= 1; end
    if (!busy && clean) begin
      clean <= dev_reset; wide <= 0; ie <= 0; on <= 0; n <= 8'hFF; arg <= 0; tmo <= 32'd3_000_000; blen <= 512; bcount <= 1; blocks <= 0; resp <= 0;
      {done, no_resp, bad_resp, timeout, bad_data, bad_seg} <= 0;
    end
    if (!rst_n) begin
      busy <= 0; clean <= 1; killed <= 0; m <= M_IDLE; d <= A_IDLE; cs <= C_OFF; ds <= D_OFF; dma_valid <= 0; sd_cmd_oe <= 0; sd_cmd_o <= 1; sd_dat_oe <= 0; sd_dat_o <= 4'hF;
      ack <= 0; err <= 0; irq <= 0;
    end
  end
endmodule
