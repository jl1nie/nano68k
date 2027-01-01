// BitBLT of the Nano: fill and copy on the 2-bit framebuffer. Contract: docs/video/blit20.md
// Registers and STATUS run on the CPU clock. The engine runs on the memory clock, four times as fast from the same PLL; the
// registers stand still while a command runs, so a toggle each way starts and ends it.
// A row of the rectangle is drawn in pieces of up to 8 destination words, right to left and from the bottom when an overlap
// asks for it. A piece reads the destination if old pixels are needed, then the source, which passes through the shifter into
// a buffer of 16 words, and writes the buffer. All of the source of a piece is read before any of it is written.
module blit20 #(
  parameter logic [22:0] FB_BASE = 23'h7C0000,       // framebuffer: byte address, aligned to its size
  parameter int FB_BYTES = 'h40000
) (
  // CPU clock
  input logic cpu_clk, cpu_reset, device_reset,      // device_reset stops a command and clears the registers
  input logic wr, input logic [3:0] index,           // registers 40 to 5E as 16-bit halves, high half first
  input logic [15:0] wdata, output logic [15:0] q,
  output logic busy,
  output logic purge, input logic purging,           // to the cache: remove the framebuffer line
  // memory clock, sdram_ctl's burst port
  input logic mem_clk, mem_reset,
  output logic b_req, b_we, output logic [20:0] b_addr, output logic [3:0] b_len, b_be0, b_be1,
  output logic [31:0] b_wdata,
  input logic b_gnt, b_wtake, b_rvalid, input logic [31:0] b_rdata
);
  localparam int AB = $clog2(FB_BYTES);              // bits of a byte offset
  localparam int PB = AB + 2;                        // of a pixel address
  localparam int WB = AB - 2;                        // of a word offset
  localparam int RB = PB - 7;                        // of an address in units of 128 pixels, which bases and pitches are
  localparam logic [20:0] FB_WORD = FB_BASE[22:2];

  // ---- registers. Only the bits that matter inside the framebuffer are kept.
  logic [15:0] dx, dy, sx, sy, width, height;
  logic [AB-1:5] dbase, sbase;
  logic [10:0] dpitch, spitch;                       // bytes a line / 32
  logic [1:0] fg, bg, op, rop;
  logic start_tgl, done_tgl, done_seen, ran;
  wire running = start_tgl != done_seen;
  // busy from the command until the cache line has gone after its end
  assign busy = running || ran || purging;
  assign purge = running ^ ran;                      // at the start and at the end
  wire set = wr && !busy;
  wire go = set && index == 4'hf;
  always_ff @(posedge cpu_clk) begin
    done_seen <= done_tgl;
    ran <= running;
    if (go) begin start_tgl <= !start_tgl; {rop, op} <= wdata[3:0]; end
    if (set) case (index)
      4'h0: dy <= wdata;
      4'h1: dx <= wdata;
      4'h2: dbase[AB-1:16] <= wdata[AB-17:0];
      4'h3: dbase[15:5] <= wdata[15:5];
      4'h4: sy <= wdata;
      4'h5: sx <= wdata;
      4'h6: sbase[AB-1:16] <= wdata[AB-17:0];
      4'h7: sbase[15:5] <= wdata[15:5];
      4'h8: dpitch <= wdata[15:5];
      4'h9: spitch <= wdata[15:5];
      4'ha: height <= wdata;
      4'hb: width <= wdata;
      4'hd: {bg, fg} <= wdata[3:0];
      default: ;
    endcase
    if (device_reset) begin
      dx <= 0; dy <= 0; sx <= 0; sy <= 0; width <= 0; height <= 0; dbase <= 0; sbase <= 0; dpitch <= 0; spitch <= 0;
      fg <= 0; bg <= 0;
    end
    if (cpu_reset) begin start_tgl <= 0; done_seen <= 0; ran <= 0; op <= 0; rop <= 0; end
  end
  always_comb case (index)
    4'h0: q = dy;
    4'h1: q = dx;
    4'h2: q = 16'(dbase[AB-1:16]);
    4'h3: q = {dbase[15:5], 5'd0};
    4'h4: q = sy;
    4'h5: q = sx;
    4'h6: q = 16'(sbase[AB-1:16]);
    4'h7: q = {sbase[15:5], 5'd0};
    4'h8: q = {dpitch, 5'd0};
    4'h9: q = {spitch, 5'd0};
    4'ha: q = height;
    4'hb: q = width;
    4'hd: q = {12'd0, bg, fg};
    default: q = 0;
  endcase

  // ---- engine
  typedef enum logic [4:0] {IDLE, MUL_D, MUL_S, ADDR_D, ADDR_S, DIRECTION, BOTTOM, ROW, ROW2, PIECE, PLAN, CHOOSE,
                            DREAD, SOURCE, SREAD, FILL, WRITE, NEXT} state_t;
  state_t state;
  logic start_q, halt;
  wire stop = halt || device_reset;                  // RESET: finish the request on its way, then no more
  wire copy = op == 2'd1;

  // one multiplier, registered on both sides: y times pitch, in units of 128 pixels
  logic [RB-1:0] mul_a;
  logic [10:0] mul_b;
  (* syn_dspstyle = "dsp" *) logic [RB-1:0] product;
  always_ff @(posedge mem_clk) product <= RB'(mul_a * mul_b);

  logic [PB-1:0] drow, srow;                         // pixel address of this row's first pixel in destination and source
  logic back;                                        // from the bottom and from the right
  logic [15:0] rows;                                 // left after this one
  wire [PB-1:0] ahead = drow - srow;                 // how far the destination is behind the source
  wire [PB-1:0] dstep = PB'({dpitch, 7'd0}), sstep = PB'({spitch, 7'd0});

  // the row
  logic [PB-1:0] delta;                              // source pixel - destination pixel
  logic [16:0] last_pixel;                           // of the row, counted from the start of its first word
  logic [12:0] left;                                 // destination words still to draw
  logic [WB-1:0] edge_word;                          // next piece: its first word, or, going back, the word after it
  logic [WB-1:0] q_word;                             // source word of destination word 0
  logic [3:0] sh;                                    // and the pixels it is shifted by
  logic [15:0] lead, tail;                           // pixels of the row's first and last word, pixel 0 in bit 15
  logic start_row;                                   // no piece of this row has been taken yet

  // the piece
  logic [WB-1:0] piece;                              // its first word
  logic [3:0] n;                                     // its words, 1 to 8
  logic has_lead, has_tail, old_needed;
  wire more = left > 13'd8;
  wire [3:0] take = more ? 4'd8 : left[3:0];
  wire [WB-1:0] piece_at = back ? edge_word - WB'(take) : edge_word;

  function automatic logic [3:0] bytes_of(input logic [15:0] m);
    bytes_of = {|m[15:12], |m[11:8], |m[7:4], |m[3:0]};
  endfunction

  // ---- buffer: one pointer for filling it, for merging into it and for writing it out
  logic [31:0] buffer [0:15];
  logic [3:0] i;
  logic [3:0] got;                                   // source words that have arrived
  logic [31:0] prev, cur;                            // two source words in address order
  logic [37:0] sh1;
  logic [31:0] sh2;
  logic have1, have2, have3;                         // what is in cur, sh1, sh2 is a word of the piece
  wire [63:0] wide = {prev, cur} << {sh[3:2], 3'd0};
  wire [31:0] old = buffer[i];
  wire at_lead = has_lead && i == 0, at_tail = has_tail && i == n - 4'd1;
  wire [15:0] pixels = (at_lead ? lead : 16'hffff) & (at_tail ? tail : 16'hffff);
  logic [31:0] mask;
  always_comb for (int p = 0; p < 16; p++) mask[2*p +: 2] = {2{pixels[p]}};
  logic [1:0] paint;                                 // fg as it was at the start: RESET clears the registers
  wire [31:0] color = {16{paint}};
  wire [31:0] fresh = copy ? sh2 : color;
  wire [31:0] combined = rop == 0 ? fresh : rop == 1 ? fresh ^ old : rop == 2 ? fresh & old : fresh | old;
  wire merging = copy ? have3 : state == FILL;
  wire arrives = state == DREAD && b_rvalid;
  always_ff @(posedge mem_clk)
    if (arrives || merging) buffer[i] <= arrives ? b_rdata : (old & ~mask) | (combined & mask);

  // From memory through the shifter: a register, two shift stages, then the merge.
  always_ff @(posedge mem_clk) begin
    if (b_rvalid) begin cur <= b_rdata; prev <= cur; end
    have1 <= state == SREAD && b_rvalid && got != 0;
    have2 <= have1;
    have3 <= have2;
    sh1 <= wide[63 -: 38];
    sh2 <= 32'((sh1 << {sh[1:0], 1'b0}) >> 6);
  end

  // ---- the burst port
  wire direct = !copy && !old_needed;                // a fill that needs no old pixels writes the colour as it is
  logic primed;                                      // b_wdata holds a word of this write
  always_ff @(posedge mem_clk) primed <= state == WRITE;
  assign b_be0 = has_lead ? bytes_of(lead) : 4'hf;
  assign b_be1 = has_tail ? bytes_of(tail) : 4'hf;

  always_ff @(posedge mem_clk) begin
    if (b_gnt) b_req <= 0;
    start_q <= start_tgl;
    halt <= stop && state != IDLE;
    case (state)
      IDLE: if (start_q != done_tgl) begin
        paint <= fg;
        if (op[1] || width == 0 || height == 0) done_tgl <= start_q; else state <= MUL_D;
      end
      MUL_D: begin mul_a <= RB'(dy); mul_b <= dpitch; state <= MUL_S; end
      MUL_S: begin mul_a <= RB'(sy); mul_b <= spitch; state <= ADDR_D; end
      ADDR_D: begin drow <= PB'({RB'(dbase[AB-1:5] + product), 7'd0}) + PB'(dx); state <= ADDR_S; end
      ADDR_S: begin
        srow <= PB'({RB'(sbase[AB-1:5] + product), 7'd0}) + PB'(sx);
        mul_a <= RB'(height - 16'd1); mul_b <= dpitch; rows <= height - 16'd1; state <= DIRECTION;
      end
      // right for rectangles that start less than half the framebuffer apart; only with equal pitches can they overlap
      DIRECTION: begin back <= copy && dpitch == spitch && ahead != 0 && !ahead[PB-1]; state <= BOTTOM; end
      BOTTOM: begin
        if (back) begin drow <= drow + {product, 7'd0}; srow <= srow + {product, 7'd0}; end
        state <= ROW;
      end
      ROW: begin
        delta <= srow - drow;
        last_pixel <= 17'(drow[3:0]) + 17'(width) - 17'd1;
        state <= ROW2;
      end
      ROW2: begin
        q_word <= delta[PB-1:4]; sh <= delta[3:0];
        left <= last_pixel[16:4] + 13'd1;
        edge_word <= back ? drow[PB-1:4] + WB'(last_pixel[16:4]) + WB'(1) : drow[PB-1:4];
        lead <= 16'hffff >> drow[3:0];
        tail <= 16'hffff << ~last_pixel[3:0];
        start_row <= 1; state <= PIECE;
      end
      PIECE: begin
        piece <= piece_at; n <= take; edge_word <= back ? piece_at : edge_word + WB'(take);
        left <= left - 13'(take);
        has_lead <= back ? !more : start_row;
        has_tail <= back ? start_row : !more;
        start_row <= 0; state <= PLAN;
      end
      PLAN: begin
        old_needed <= rop != 0 || (has_lead && drow[1:0] != 0) || (has_tail && last_pixel[1:0] != 2'd3);
        state <= CHOOSE;
      end
      CHOOSE: begin
        i <= 0;
        if (stop) state <= NEXT;
        else if (old_needed) begin b_req <= 1; b_we <= 0; b_addr <= FB_WORD | 21'(piece); b_len <= n; state <= DREAD; end
        else if (copy) state <= SOURCE;
        else begin b_req <= 1; b_we <= 1; b_addr <= FB_WORD | 21'(piece); b_len <= n; state <= WRITE; end
      end
      DREAD: if (b_rvalid) begin
        i <= i + 4'd1;
        if (i == n - 4'd1) begin i <= 0; state <= copy ? SOURCE : FILL; end
      end
      SOURCE: begin                                  // one word more than the piece, for the shifter
        got <= 0; i <= 0;
        if (stop) state <= NEXT;
        else begin b_req <= 1; b_we <= 0; b_addr <= FB_WORD | 21'(WB'(piece + q_word)); b_len <= n + 4'd1; state <= SREAD; end
      end
      SREAD: begin
        if (b_rvalid) got <= got + 4'd1;
        if (have3) i <= i + 4'd1;
      end
      FILL: i <= i + 4'd1;
      WRITE: if (b_wtake && i == n) state <= NEXT;   // i is one ahead: b_wdata is a register
      NEXT: begin
        if (left != 0 && !stop) state <= PIECE;
        else if (rows != 0 && !stop) begin
          rows <= rows - 16'd1;
          drow <= back ? drow - dstep : drow + dstep;
          srow <= back ? srow - sstep : srow + sstep;
          state <= ROW;
        end else begin done_tgl <= start_q; state <= IDLE; end
      end
      default: state <= IDLE;
    endcase

    // The buffer is complete after the last merge: ask for the write, or give it up.
    if (merging && i == n - 4'd1) begin
      i <= 0;
      if (stop) state <= NEXT;
      else begin b_req <= 1; b_we <= 1; b_addr <= FB_WORD | 21'(piece); b_len <= n; state <= WRITE; end
    end
    // The first word to write is set up in the clock after the request, before it can be taken; each next one as the last goes.
    if (state == WRITE && (!primed || b_wtake)) begin b_wdata <= direct ? color : old; i <= i + 4'd1; end

    if (mem_reset) begin state <= IDLE; b_req <= 0; start_q <= 0; done_tgl <= 0; halt <= 0; end
  end
endmodule
