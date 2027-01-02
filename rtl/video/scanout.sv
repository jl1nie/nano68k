// Grayscale line-buffered scanout. Contract: docs/video/scanout.md
// The portrait picture of mode 0 is portrait.sv, which shares the timing and the memory port: docs/video/portrait.md
module scanout #(
  parameter int BW = 32, COLS = 16, GROUPS = 12    // portrait: word width, strip width, fetch groups a line
) (
  input logic pix_clk, pix_reset, mem_clk, mem_reset,
  input logic enable, mode, depth2,        // mode, depth2, turn, base, palette: static while enabled
  input logic [1:0] turn,                  // 1 monitor turned clockwise, 2 counterclockwise; ignored in mode 1
  input logic [20:0] base,
  input logic [31:0] palette,
  output logic underrun,
  output logic base_taken,            // mem_clk: base is read for the frame now starting
  output logic req, input logic gnt,
  output logic [20:0] addr, output logic [3:0] len,
  output logic [5:0] step,            // words between the words of a burst: 1 in landscape
  input logic rvalid, input logic [BW-1:0] rdata,     // landscape uses bits 31:0
  output logic de, hsync, vsync, output logic [7:0] gray
);
  // ---- pixel domain: timing ----
  wire [11:0] ht  = mode ? 12'd2200 : 12'd1650, ha  = mode ? 12'd1920 : 12'd1280;
  wire [11:0] hs0 = mode ? 12'd2008 : 12'd1390, hs1 = mode ? 12'd2052 : 12'd1430;
  wire [10:0] vt  = mode ? 11'd1125 : 11'd750,  va  = mode ? 11'd1080 : 11'd720;
  wire [10:0] vs0 = mode ? 11'd1084 : 11'd725,  vs1 = mode ? 11'd1089 : 11'd730;
  wire [11:0] px0 = mode ? 12'd400 : 12'd0,     px1 = mode ? 12'd1520 : 12'd1280;
  wire [10:0] py0 = mode ? 11'd124 : 11'd0,     py1 = mode ? 11'd956 : 11'd720;
  wire [6:0]  words = mode ? (depth2 ? 7'd70 : 7'd35) : (depth2 ? 7'd80 : 7'd40);

  logic [11:0] cx;
  logic [10:0] cy, cy1, cy2;               // this line, the next, the one after
  logic line_end, pic1, pic2, first2;      // registered one clock before use
  logic [1:0] en_s, done_s, seq, done_seq;
  logic done_d, done_tgl, start_tgl, start_first;
  logic run, line_ok, show, rbuf, under_p;
  wire portrait = !mode && (turn[0] ^ turn[1]);
  wire p_show, p_late; wire [1:0] p_value;

  always_ff @(posedge pix_clk) begin
    line_end <= cx == ht - 12'd2;
    pic1   <= cy1 >= py0 && cy1 < py1;
    pic2   <= cy2 >= py0 && cy2 < py1;
    first2 <= cy2 == py0;
    en_s   <= {en_s[0], enable};
    done_s <= {done_s[0], done_tgl};
    done_d <= done_s[1];
    if (done_s[1] != done_d && done_seq == seq) line_ok <= 1;
    if (line_end) begin
      cx <= 0; cy <= cy1; cy1 <= cy2; cy2 <= cy2 == vt - 11'd1 ? 11'd0 : cy2 + 11'd1;
      // The line fetched during this scanline is shown next, or blanked.
      show <= run && pic1 && line_ok;
      if (run && pic1 && !line_ok) under_p <= 1;
      rbuf <= seq[0];
      line_ok <= 0;
      if (pic2 && (run || first2) && en_s[1] && !portrait) begin
        run <= 1; seq <= seq + 1'b1; start_first <= first2; start_tgl <= !start_tgl;
      end
    end else cx <= cx + 12'd1;
    if (p_late) under_p <= 1;
    if (!en_s[1]) begin run <= 0; show <= 0; under_p <= 0; end
    if (pix_reset) begin
      cx <= 0; cy <= va; cy1 <= va + 11'd1; cy2 <= va + 11'd2;   // start in vertical blank
      line_end <= 0; en_s <= 0; done_s <= 0; done_d <= 0;
      seq <= 0; start_tgl <= 0; start_first <= 0; run <= 0; line_ok <= 0; show <= 0; under_p <= 0;
    end
  end

  // ---- pixel domain: three-stage pixel pipeline ----
  logic [31:0] buffer [0:255];
  logic [31:0] word1;
  logic [4:0] n1;
  logic [1:0] v2;
  logic de1, hs1q, vs1q, on1, de2, hs2q, vs2q, on2;
  wire [10:0] n0 = 11'(cx - px0);
  always_ff @(posedge pix_clk)
    word1 <= buffer[{rbuf, depth2 ? n0[10:4] : {1'b0, n0[10:5]}}];
  always_ff @(posedge pix_clk) begin
    n1   <= n0[4:0];
    de1  <= cx < ha && cy < va;
    on1  <= (portrait ? p_show : show) && cx >= px0 && cx < px1;
    hs1q <= cx >= hs0 && cx < hs1;
    vs1q <= (cy > vs0 || (cy == vs0 && cx >= hs0)) && (cy < vs1 || (cy == vs1 && cx < hs0));
    v2   <= depth2 ? word1[{~n1[3:0], 1'b0} +: 2] : {2{word1[~n1]}};
    {de2, on2, hs2q, vs2q} <= {de1, on1, hs1q, vs1q};
    gray <= on2 ? palette[{portrait ? p_value : v2, 3'b000} +: 8] : 8'd0;
    {de, hsync, vsync} <= {de2, hs2q, vs2q};
    if (pix_reset) begin
      {de1, on1, hs1q, vs1q, de2, on2, hs2q, vs2q, de, hsync, vsync} <= 0;
    end
  end

  // ---- memory domain: line fetch in bursts of up to eight words ----
  typedef enum logic [1:0] {IDLE, REQ, DATA} state_t;
  state_t state;
  logic [1:0] start_s, under_s, cur_seq;
  logic [20:0] line_addr;
  logic start_d, fresh, drop;
  logic [20:0] line_base;
  logic [6:0] left, wp;
  logic [3:0] beats;
  wire start = start_s[1] != start_d;
  wire p_busy, p_req, p_taken; wire [20:0] p_addr; wire [5:0] p_step;
  // Only one of the two fetches has a request in hand at a time.
  assign req = p_req || state == REQ;
  assign addr = p_busy ? p_addr : line_addr;
  wire [3:0] l_len = left > 7'd8 ? 4'd8 : left[3:0];
  assign len = p_busy ? 4'd8 : l_len;
  assign step = p_busy ? p_step : 6'd1;
  assign underrun = under_s[1] && enable;
  assign base_taken = (start && start_first) || p_taken;

  always_ff @(posedge mem_clk)
    if (state == DATA && rvalid) buffer[{cur_seq[0], wp}] <= rdata[31:0];

  always_ff @(posedge mem_clk) begin
    start_s <= {start_s[0], start_tgl}; start_d <= start_s[1];
    under_s <= {under_s[0], under_p};
    case (state)
      IDLE: if (fresh && enable && !p_busy) begin
        fresh <= 0; drop <= 0; cur_seq <= seq;
        line_addr <= line_base; left <= words; wp <= 0; state <= REQ;
      end
      REQ: if (gnt) begin beats <= l_len; state <= DATA; end
      DATA: if (rvalid) begin
        wp <= wp + 7'd1; line_addr <= line_addr + 21'd1; left <= left - 7'd1; beats <= beats - 4'd1;
        if (beats == 4'd1) begin
          if (drop || left == 7'd1) state <= IDLE; else state <= REQ;
          if (!drop && left == 7'd1) begin done_seq <= cur_seq; done_tgl <= !done_tgl; end
        end
      end
      default: state <= IDLE;
    endcase
    // A new line or a disable abandons the rest of the current one.
    if (start) begin
      line_base <= start_first ? base : line_base + 21'(words);
      fresh <= 1; drop <= 1;
    end
    if (!enable) begin fresh <= 0; drop <= 1; end
    if (mem_reset) begin
      state <= IDLE; start_s <= 0; start_d <= 0; under_s <= 0; fresh <= 0; drop <= 0;
      done_tgl <= 0; done_seq <= 0; cur_seq <= 0; left <= 0;
    end
  end

  portrait #(.BW(BW), .COLS(COLS), .GROUPS(GROUPS)) turned(.pix_clk, .pix_reset, .mem_clk, .mem_reset,
    .on(portrait), .turn2(turn[1]), .en(en_s[1]), .depth2, .line_end, .cx, .cy1, .show(p_show), .late(p_late),
    .value(p_value), .enable, .hold(state != IDLE), .base, .busy(p_busy), .base_taken(p_taken), .req(p_req), .gnt,
    .addr(p_addr), .step(p_step), .rvalid, .rdata);
endmodule
