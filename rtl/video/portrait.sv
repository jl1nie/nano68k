// Portrait picture for a monitor turned by 90 degrees: strip fetch, strip buffers and pixel values. Contract: docs/video/portrait.md
// scanout owns the timing and the memory port. A strip is COLS picture columns, all 1280 picture lines, one BW-bit word a line.
module portrait #(
  parameter int BW = 32, COLS = 16,          // BW = 2*COLS: 32 and 16, or 128 and 64
  parameter int GROUPS = 12                  // groups of eight picture lines per signal line
) (
  input logic pix_clk, pix_reset, mem_clk, mem_reset,
  // pixel domain
  input logic on, turn2, en, depth2,         // on: portrait chosen; turn2: counterclockwise; en: enable as seen here
  input logic line_end,                      // last clock of a scanline
  input logic [11:0] cx,
  input logic [10:0] cy1,                    // the line that follows
  output logic show,                         // this line has its strip
  output logic late,                         // a strip starts without its data
  output logic [1:0] value,                  // pixel, in the same clock as scanout's landscape value
  // memory domain
  input logic enable, hold,                  // hold: the landscape fetch has the port
  input logic [20:0] base,
  output logic busy,                         // the port is ours
  output logic base_taken,
  output logic req, input logic gnt,
  output logic [20:0] addr, output logic [5:0] step,   // eight words, step apart
  input logic rvalid, input logic [BW-1:0] rdata
);
  localparam int LC = $clog2(COLS);
  localparam int STRIPS = (720 + COLS - 1) / COLS;
  localparam int PERIOD = 1650 / GROUPS;
  localparam int LAST = 1280 / 8 - 1;        // groups of a strip, less one

  // ---- pixel domain: which strip is fetched and shown
  logic run, showing, filling, sbuf, rbuf, start_tgl, cmd_first, tick_tgl;
  logic sfirst, top, over, go;               // about cy1, registered one clock before use
  logic [9:0] u1;                            // picture column of the next line
  logic [1:0] ready, held, seq, done_seq, done_s;
  logic done_d, done_tgl;
  logic [5:0] nth, cmd_strip;                // place in the order shown; strip from the left
  logic [10:0] pc;
  logic [3:0] ticks;
  // Strips are shown from the left when counterclockwise, from the right when clockwise.
  wire ccw = turn2;
  wire live = run && (showing || top);
  wire first_line = line_end && live && sfirst;
  wire free = line_end && showing && (sfirst || over);  // the strip on screen is done with
  wire issue = run && !filling && held != 2'd2 && !line_end;
  assign late = first_line && !ready[sbuf];

  always_ff @(posedge pix_clk) begin
    sfirst <= cy1 < 11'd720 && (cy1 == 0 || cy1[LC-1:0] == (ccw ? LC'(0) : LC'(720 % COLS)));
    top  <= cy1 == 0;
    over <= cy1 == 11'd720;
    go   <= cy1 == 11'd656;                  // time for the first strips before the picture
    u1   <= ccw ? cy1[9:0] : 10'd719 - cy1[9:0];
    done_s <= {done_s[0], done_tgl};
    done_d <= done_s[1];
    if (done_s[1] != done_d && done_seq == seq) begin ready[seq[0]] <= 1; filling <= 0; end
    if (line_end && go && on && en) run <= 1;
    if (free) held <= held - 2'd1;
    if (line_end && over) begin showing <= 0; show <= 0; end
    if (first_line) begin
      showing <= 1; show <= ready[sbuf]; rbuf <= sbuf; sbuf <= !sbuf;
      if (!ready[sbuf]) filling <= 0;        // too late: give it up and go on with the next
    end
    if (issue) begin
      seq <= seq + 2'd1; start_tgl <= !start_tgl; ready[!seq[0]] <= 0;
      cmd_first <= nth == 0;
      cmd_strip <= ccw ? nth : 6'(STRIPS - 1) - nth;
      nth <= nth == 6'(STRIPS - 1) ? 6'd0 : nth + 6'd1;
      filling <= 1; held <= held + 2'd1;
    end
    if (!run) begin held <= 0; filling <= 0; nth <= 0; showing <= 0; show <= 0; sbuf <= !seq[0]; end
    if (!en) begin run <= 0; show <= 0; end
    // Fetch groups are let out evenly over the scanline.
    if (line_end) begin pc <= 0; ticks <= 0; tick_tgl <= !tick_tgl; end
    else if (pc == 11'(PERIOD - 1)) begin
      pc <= 0;
      if (ticks != 4'(GROUPS - 1)) begin ticks <= ticks + 4'd1; tick_tgl <= !tick_tgl; end
    end else pc <= pc + 11'd1;
    if (pix_reset) begin
      run <= 0; showing <= 0; show <= 0; filling <= 0; held <= 0; nth <= 0; ready <= 0; seq <= 0; sbuf <= 0; rbuf <= 0;
      start_tgl <= 0; cmd_first <= 0; cmd_strip <= 0; done_s <= 0; done_d <= 0; pc <= 0; ticks <= 0; tick_tgl <= 0;
    end
  end

  // ---- strip buffers: 2 x 1280 words of BW bits in block RAMs.
  // BW = 32 (Nano): five banks of 512, so that no block RAM is wasted.
  // BW = 128 (138K): three banks of 1024, that is 16 bits a block. A GW5AST block used with 32 bits takes two places,
  // so these 24 places are fewer than the 40 of five banks of 512, although the last 512 words are not used.
  localparam int BAW = BW == 128 ? 10 : 9;   // address bits of a bank
  localparam int BANKS = BW == 128 ? 3 : 5;
  logic [11:0] wa, ra;                       // buffer * 1280 + picture line
  logic [BW-1:0] q [BANKS];
  logic [BW-1:0] word;
  logic [11-BAW:0] bank;
  logic [LC-1:0] col;                        // column in the strip, constant for a scanline
  logic odd;                                 // one bit: which half of the word

  for (genvar b = 0; b < BANKS; b++) begin : banks
    logic [BW-1:0] mem [0:2**BAW-1];
    always_ff @(posedge mem_clk) if (state == DATA && rvalid && wa[11:BAW] == (12-BAW)'(b)) mem[wa[BAW-1:0]] <= rdata;
    always_ff @(posedge pix_clk) q[b] <= mem[ra[BAW-1:0]];
  end

  // The address runs one pixel ahead, which gives the bank select a pipeline stage of its own.
  // load is high in the last clock but one of a scanline (of 1650: portrait is mode 0 only).
  logic load;
  wire next_buf = sfirst && live ? sbuf : rbuf;
  always_ff @(posedge pix_clk) begin
    load <= cx == 12'd1647;
    if (load) ra <= next_buf ? (ccw ? 12'd2559 : 12'd1280) : (ccw ? 12'd1279 : 12'd0);
    else ra <= ccw ? ra - 12'd1 : ra + 12'd1;
    if (line_end) begin col <= u1[LC-1:0]; odd <= u1[LC]; end
    bank <= ra[11:BAW];
    word <= q[bank];
    value <= depth2 ? word[{~col, 1'b0} +: 2] : {2{word[{~odd, ~col}]}};
  end

  // ---- memory domain: a strip in groups of eight picture lines, one group per tick
  typedef enum logic [1:0] {IDLE, WAIT, REQ, DATA} state_t;
  state_t state;
  logic [2:0] start_s, tick_s;
  logic fresh, drop, credit;
  logic [1:0] cur_seq;
  logic [20:0] frame_base;
  logic [7:0] todo;
  logic [2:0] beats;
  wire start = start_s[2] != start_s[1];
  wire tick = tick_s[2] != tick_s[1];
  // Offset of the strip's word in a picture line. With one bit two strips share a word.
  wire [20:0] chunk = 21'(depth2 ? cmd_strip : cmd_strip >> 1) << $clog2(BW / 32);
  assign busy = state != IDLE;
  assign req = state == REQ;
  assign base_taken = start && cmd_first;

  always_ff @(posedge mem_clk) begin
    start_s <= {start_s[1:0], start_tgl};
    tick_s <= {tick_s[1:0], tick_tgl};
    if (start && cmd_first) frame_base <= base;
    case (state)
      IDLE: if (fresh && enable && !hold) begin
        fresh <= 0; drop <= 0; credit <= 0; cur_seq <= seq;
        addr <= frame_base + chunk; step <= depth2 ? 6'd48 : 6'd24;
        wa <= seq[0] ? 12'd1280 : 12'd0; todo <= 8'(LAST); state <= WAIT;
      end
      WAIT: if (drop || !enable) state <= IDLE; else if (credit) begin credit <= 0; state <= REQ; end
      REQ: if (gnt) begin beats <= 3'd7; state <= DATA; end
      DATA: if (rvalid) begin
        wa <= wa + 12'd1; beats <= beats - 3'd1;
        if (beats == 0) begin
          addr <= addr + 21'({step, 3'b000}); todo <= todo - 8'd1;
          state <= drop || todo == 0 ? IDLE : WAIT;
          if (!drop && todo == 0) begin done_seq <= cur_seq; done_tgl <= !done_tgl; end
        end
      end
    endcase
    if (tick) credit <= 1;
    // A new strip or a disable abandons the rest of the current one, never a request.
    if (start) begin fresh <= 1; drop <= 1; end
    if (!enable) begin fresh <= 0; drop <= 1; end
    if (mem_reset) begin
      state <= IDLE; start_s <= 0; tick_s <= 0; fresh <= 0; drop <= 0; credit <= 0;
      done_tgl <= 0; done_seq <= 0; cur_seq <= 0; frame_base <= 0; step <= 6'd24;
    end
  end
endmodule
