// BitBLT of the 138K: fill, copy and 1-bit expansion on the 2-bit framebuffer. Contract: docs/video/display138.md
// One destination memory line at a time: its mask, its source through a shifter in three stages, the destination itself
// if a byte or the raster operation needs it, one write. Both are read ahead, at most 4 reads outstanding.
module blit #(
  parameter logic [26:0] FB_BASE = 27'h7F80000      // framebuffer, 512 KiB, aligned to its size
) (
  input  logic         clk, rst_n, dev_reset,       // dev_reset stops a command and clears the registers
  // registers 40 to 5C of the display's page
  input  logic         wr,                          // one clock per write
  input  logic [2:0]   index,
  input  logic [31:0]  wdata,
  output logic [31:0]  q,                           // read back, of the register at index
  output logic         busy,
  output logic         done,                        // one clock: the last write has been taken
  input  logic         l2_idle,                     // L2's memory port has no request: its stores are on their way
  // memory: whole lines
  output logic         m_valid,
  input  logic         m_ready,
  output logic         m_write,
  output logic [26:5]  m_addr,
  output logic [255:0] m_wdata,
  output logic [31:0]  m_be,
  input  logic         m_rvalid,
  input  logic [255:0] m_rdata
);
  localparam logic [1:0] FILL = 0, COPY = 1, EXPAND = 2;

  // ---- registers. Addresses count in lines of 32 bytes; only the bits that matter in 512 KiB are kept.
  logic [15:0] dx, dy, sx, sy, width, height;
  logic [13:0] dbase, sbase;
  logic [10:0] dpitch, spitch;
  logic [1:0] fg, bg, op, rop;
  logic clear_bg;                                   // transparent
  wire set = wr && !busy;
  wire go = set && index == 3'd7;
  always_ff @(posedge clk) begin
    if (set) case (index)
      3'd0: {dy, dx} <= wdata;
      3'd1: dbase <= wdata[18:5];
      3'd2: {sy, sx} <= wdata;
      3'd3: sbase <= wdata[18:5];
      3'd4: begin dpitch <= wdata[31:21]; spitch <= wdata[15:5]; end
      3'd5: {height, width} <= wdata;
      3'd6: {bg, fg} <= wdata[3:0];
      default: {clear_bg, rop, op} <= wdata[4:0];
    endcase
    if (!rst_n || dev_reset) begin
      dx <= 0; dy <= 0; sx <= 0; sy <= 0; width <= 0; height <= 0; dbase <= 0; sbase <= 0; dpitch <= 0; spitch <= 0;
      fg <= 0; bg <= 0; op <= 0; rop <= 0; clear_bg <= 0;
    end
  end
  always_comb case (index)
    3'd0: q = {dy, dx};
    3'd1: q = {13'd0, dbase, 5'd0};
    3'd2: q = {sy, sx};
    3'd3: q = {13'd0, sbase, 5'd0};
    3'd4: q = {dpitch, 5'd0, spitch, 5'd0};
    3'd5: q = {height, width};
    3'd6: q = {28'd0, bg, fg};
    default: q = 0;
  endcase

  typedef enum logic [3:0] {IDLE, ROW_D, ROW_S, DIRECTION, LAST_D, LAST_S, SYNC, ROW, LINE, SRC, SH2, SH3, MIX, DREAD,
                            MERGE, WRITE} state_t;
  state_t state;
  logic drain;                                      // stopped by dev_reset: take what was asked, then idle
  logic empty_done;                                 // a command that draws nothing has been given
  assign busy = state != IDLE || drain;
  wire copy = op == COPY, expand = op == EXPAND, sourced = copy || expand;
  wire see_through = clear_bg && expand;

  // ---- setup: the first pixel of the first row to be drawn, with one multiplier
  logic back;                                       // from the bottom and from the right
  logic [20:0] drow;                                // pixel address of this row's first destination pixel
  logic [21:0] srow;                                // bit address of this row's first source pixel
  wire [15:0] mul_a = state == ROW_D ? dy : state == ROW_S ? sy : height - 16'd1;
  wire [10:0] mul_b = state == ROW_D || state == LAST_D ? dpitch : spitch;
  wire [13:0] product = 14'(mul_a * mul_b);
  wire [20:0] ahead = drow - srow[21:1];            // how far the destination is behind the source, modulo the framebuffer
  wire overlap_back = dpitch == spitch && ahead != 0 && !ahead[20];  // right for starts less than 256 KiB apart
  wire [20:0] drow_step = 21'({dpitch, 7'd0});                      // a row in pixels: pitch bytes * 4
  wire [21:0] srow_step = 22'({spitch, 8'd0});                      // a row in bits: pitch bytes * 8

  // ---- this row's destination lines
  wire [6:0] first_pixel = drow[6:0];
  wire [16:0] span = 17'(first_pixel) + 17'(width) - 17'd1;
  wire [9:0] last_line = span[16:7];
  wire [21:0] srow0 = srow - (copy ? 22'({first_pixel, 1'b0}) : 22'(first_pixel));   // source bit at pixel 0 of line 0
  wire [21:0] line_bits = copy ? 22'd256 : 22'd128;                    // source bits of one destination line
  wire [21:0] range_bits = (copy ? {4'd0, last_line, 8'd0} : {5'd0, last_line, 7'd0}) + line_bits - 22'd1;

  // ---- the line in hand
  logic [9:0] line;                                 // within the row
  logic [15:0] rows;                                // left after this one
  wire at_end = line == (back ? 10'd0 : last_line);
  wire [13:0] line_addr = drow[20:7] + 14'(line);
  wire [21:0] sbit = srow0 + (copy ? {4'd0, line, 8'd0} : {5'd0, line, 7'd0});
  wire [21:0] sbit_last = sbit + line_bits - 22'd1;
  wire [13:0] want0 = sbit[21:8], want1 = sbit_last[21:8];

  // ---- source lines are read ahead: the range of each row in turn, in the order of use
  logic w_on;                                       // more to read
  logic [21:0] w_srow0;
  logic [15:0] w_rows;
  logic [9:0] w_line;                               // within the row's range
  wire [21:0] w_end = w_srow0 + range_bits;
  wire [9:0] w_count = 10'(w_end[21:8] - w_srow0[21:8]);              // lines of the range, less one
  wire [9:0] w_offset = back ? w_count - w_line : w_line;
  wire [13:0] w_addr = w_srow0[21:8] + 14'(w_offset);

  // ---- destination lines that must be read before they are written: the first and last of a row if a byte there is shared,
  // all of them for a raster operation. They too are read ahead, except with transparency, where the source decides, and
  // with rows that share a byte, where a line must not be read before the row before it is written.
  wire ahead_ok = !see_through && 17'({dpitch, 7'd0}) >= 17'(width) + 17'd3;
  logic v_on;                                       // more to walk
  logic [13:0] v_row;                               // first line of the row
  logic [15:0] v_rows;
  logic [9:0] v_line;                               // in the order of use
  wire [9:0] v_at = back ? last_line - v_line : v_line;
  wire [6:0] v_low = v_at == 0 ? first_pixel : 7'd0;
  wire [6:0] v_high = v_at == last_line ? span[6:0] : 7'd127;
  wire v_need = rop != 0 || v_low[1:0] != 0 || v_high[1:0] != 2'd3;
  logic [255:0] dfifo[2];
  logic dfifo_in, dfifo_out;
  logic [1:0] dstored, dflight;                     // lines in that fifo, reads of it not yet answered

  // ---- reads under way, and the source lines that have arrived
  logic [255:0] fifo[4] /* synthesis syn_ramstyle = "distributed_ram" */;   // not block RAM: two places each (32 bits)
  logic [1:0] fifo_in, fifo_out;
  logic [2:0] stored, reads;                        // lines in the fifo, reads not yet answered
  logic [3:0] is_dst;                               // what each outstanding read is for
  logic [1:0] kind_in, kind_out;
  wire answer_dst = m_rvalid && is_dst[kind_out];
  wire answer_src = m_rvalid && !is_dst[kind_out];
  wire [2:0] src_reads = reads - 3'(dflight);

  // ---- the two source lines at the shifter, with their addresses
  logic [255:0] lo, hi;
  logic [13:0] lo_at, hi_at, next_at;
  logic lo_ok, hi_ok;
  wire have0 = (lo_ok && lo_at == want0) || (hi_ok && hi_at == want0);
  wire have1 = want1 == want0 || (hi_ok && hi_at == want1);
  wire window_ok = have0 && have1;
  wire take = state == SRC && !window_ok && stored != 0;
  wire [255:0] left = lo_ok && lo_at == want0 ? lo : hi;
  wire [21:0] c_end = srow0 + range_bits;

  logic [319:0] sh1;
  logic [263:0] sh2;
  logic [255:0] shifted;
  wire [511:0] wide = {left, hi} << {sbit[7:6], 6'd0};

  // ---- mask of the line, pixel 0 in bit 127
  wire [6:0] low = line == 0 ? first_pixel : 7'd0;
  wire [6:0] high = line == last_line ? span[6:0] : 7'd127;
  logic [127:0] mask;
  wire [127:0] in_area = ({128{1'b1}} >> low) & ~(({128{1'b1}} >> high) >> 1);
  logic [31:0] any, all;
  always_comb
    for (int b = 0; b < 32; b++) begin any[31-b] = |mask[127 - 4*b -: 4]; all[31-b] = &mask[127 - 4*b -: 4]; end
  wire shared_edge = low[1:0] != 0 || high[1:0] != 2'd3;             // a byte at an edge is only partly inside
  wire need_first = rop != 0 || (!see_through && shared_edge);       // known before the source
  wire need_after = see_through && (rop != 0 || (any & ~all) != 0);  // known after it

  // ---- the line's pixels
  // bit i of x in both bits of pixel i
  function automatic logic [255:0] spread(logic [127:0] x);
    logic [255:0] y;
    y = {128'd0, x};
    y = (y | y << 64) & {2{{64'd0, {64{1'b1}}}}};
    y = (y | y << 32) & {4{{32'd0, {32{1'b1}}}}};
    y = (y | y << 16) & {8{32'h0000FFFF}};
    y = (y | y << 8) & {16{16'h00FF}};
    y = (y | y << 4) & {32{8'h0F}};
    y = (y | y << 2) & {64{4'h3}};
    y = (y | y << 1) & {128{2'h1}};
    return y | y << 1;
  endfunction
  logic [255:0] pixels;
  wire [255:0] dst = dfifo[dfifo_out];
  wire [255:0] ones = spread(shifted[255:128]), written_bits = spread(mask);        // the source of 1 bit a pixel, and the mask
  wire [255:0] coloured = op == FILL ? {128{fg}} : expand ? (ones & {128{fg}}) | (~ones & {128{bg}}) : shifted;
  wire [255:0] combined = rop == 0 ? pixels : rop == 1 ? pixels ^ dst : rop == 2 ? pixels & dst : pixels | dst;
  wire [255:0] merged = (written_bits & combined) | (~written_bits & dst);

  // ---- one request register for everything
  wire free = !m_valid || m_ready;
  wire dst_room = reads < 3'd4 && 3'(dstored) + 3'(dflight) < 3'd2;
  wire need = see_through ? need_after : need_first;                  // the line in hand is read
  wire ask_dst = free && dst_room && !ahead_ok && dstored == 0 && dflight == 0 &&
                 ((state == LINE && need_first && !see_through) || (state == DREAD && see_through && need_after));
  wire put = free && state == MERGE && any != 0;
  wire walk_dst = free && dst_room && v_on && !ask_dst && !put && !drain;
  wire src_room = reads < 3'd4 && 4'(stored) + 4'(src_reads) < 4'd4;
  wire prefetch = free && src_room && w_on && !ask_dst && !put && !(walk_dst && v_need) && !drain;
  wire ask_ahead = walk_dst && v_need;
  wire written = state == WRITE && m_ready;
  wire line_over = written || (state == MERGE && any == 0);
  wire used = line_over && need;
  assign done = (line_over && at_end && rows == 0) || empty_done;

  always_ff @(posedge clk) begin
    if (m_ready) m_valid <= 0;                      // a request is never withdrawn
    if (ask_dst) begin m_valid <= 1; m_write <= 0; m_addr <= FB_BASE[26:5] + 22'(line_addr); end
    if (ask_ahead) begin m_valid <= 1; m_write <= 0; m_addr <= FB_BASE[26:5] + 22'(14'(v_row + 14'(v_at))); end
    if (v_on && (ask_ahead || !v_need)) begin
      if (v_line == last_line) begin
        v_line <= 0; v_rows <= v_rows - 16'd1;
        v_row <= back ? v_row - drow_step[20:7] : v_row + drow_step[20:7];
        if (v_rows == 0) v_on <= 0;
      end else v_line <= v_line + 10'd1;
    end
    if (put) begin m_valid <= 1; m_write <= 1; m_addr <= FB_BASE[26:5] + 22'(line_addr); m_wdata <= merged; m_be <= any; end
    if (prefetch) begin
      m_valid <= 1; m_write <= 0; m_addr <= FB_BASE[26:5] + 22'(w_addr);
      if (w_line == w_count) begin
        w_line <= 0; w_rows <= w_rows - 16'd1;
        w_srow0 <= back ? w_srow0 - srow_step : w_srow0 + srow_step;
        if (w_rows == 0) w_on <= 0;
      end else w_line <= w_line + 10'd1;
    end

    // reads under way
    if (ask_dst || ask_ahead || prefetch) begin is_dst[kind_in] <= !prefetch; kind_in <= kind_in + 2'd1; end
    if (m_rvalid) kind_out <= kind_out + 2'd1;
    reads <= reads + 3'(ask_dst || ask_ahead || prefetch) - 3'(m_rvalid);
    if (answer_src) begin fifo[fifo_in] <= m_rdata; fifo_in <= fifo_in + 2'd1; end
    stored <= stored + 3'(answer_src) - 3'(take);
    if (answer_dst) begin dfifo[dfifo_in] <= m_rdata; dfifo_in <= !dfifo_in; end
    dflight <= dflight + 2'(ask_dst || ask_ahead) - 2'(answer_dst);
    dstored <= dstored + 2'(answer_dst) - 2'(used);
    if (used) dfifo_out <= !dfifo_out;

    // source window: the next line in address order comes in at its side
    if (take) begin
      fifo_out <= fifo_out + 2'd1;
      next_at <= back ? next_at - 14'd1 : next_at + 14'd1;
      if (back) begin hi <= lo; hi_at <= lo_at; hi_ok <= lo_ok; lo <= fifo[fifo_out]; lo_at <= next_at; lo_ok <= 1; end
      else begin lo <= hi; lo_at <= hi_at; lo_ok <= hi_ok; hi <= fifo[fifo_out]; hi_at <= next_at; hi_ok <= 1; end
    end

    empty_done <= 0;
    case (state)
      IDLE: if (go && !drain) begin
        if (wdata[1:0] == 2'd3 || width == 0 || height == 0) empty_done <= 1; else state <= ROW_D;
      end
      ROW_D: begin drow <= {14'(dbase + product), 7'd0} + 21'(dx); state <= ROW_S; end
      ROW_S: begin
        srow <= {14'(sbase + product), 8'd0} + (copy ? 22'({sx, 1'b0}) : 22'(sx));
        state <= DIRECTION;
      end
      DIRECTION: begin back <= copy && overlap_back; state <= LAST_D; end
      LAST_D: begin if (back) drow <= drow + {product, 7'd0}; state <= LAST_S; end
      LAST_S: begin
        if (back) srow <= srow + {product, 8'd0};
        rows <= height - 16'd1; state <= SYNC;
      end
      // CPU writes still in L2's store buffer go to memory first
      SYNC: if (l2_idle) begin
        w_srow0 <= srow0; w_rows <= rows; w_line <= 0; w_on <= sourced; state <= ROW;
        v_row <= drow[20:7]; v_rows <= rows; v_line <= 0; v_on <= ahead_ok;
      end
      ROW: begin
        line <= back ? last_line : 10'd0; next_at <= back ? c_end[21:8] : srow0[21:8]; lo_ok <= 0; hi_ok <= 0;
        state <= LINE;
      end
      LINE: begin
        mask <= in_area;
        if (ahead_ok || see_through || !need_first || ask_dst) state <= sourced ? SRC : MIX;
      end
      SRC: if (window_ok) begin sh1 <= wide[511 -: 320]; state <= SH2; end
      SH2: begin sh2 <= 264'((sh1 << {sbit[5:3], 3'd0}) >> 56); state <= SH3; end
      SH3: begin shifted <= 256'((sh2 << sbit[2:0]) >> 8); state <= MIX; end
      MIX: begin
        if (see_through) mask <= mask & shifted[255:128];
        pixels <= coloured;
        state <= see_through || (need_first && dstored == 0) ? DREAD : MERGE;
      end
      DREAD: if (!need || dstored != 0) state <= MERGE;
      MERGE: if (put) state <= WRITE;
      default: ;                                    // WRITE: until the memory port takes it
    endcase
    if (line_over) begin
      if (!at_end) begin line <= back ? line - 10'd1 : line + 10'd1; state <= LINE; end
      else if (rows == 0) state <= IDLE;
      else begin
        rows <= rows - 16'd1;
        drow <= back ? drow - drow_step : drow + drow_step;
        srow <= back ? srow - srow_step : srow + srow_step;
        state <= ROW;
      end
    end

    if (dev_reset && state != IDLE) begin state <= IDLE; drain <= 1; w_on <= 0; v_on <= 0; end
    if ((drain && reads == 0 && !m_valid) || (state == IDLE && !drain && go)) begin
      drain <= 0; fifo_in <= 0; fifo_out <= 0; stored <= 0; dfifo_in <= 0; dfifo_out <= 0; dstored <= 0; dflight <= 0;
    end
    if (!rst_n) begin
      state <= IDLE; drain <= 0; empty_done <= 0; m_valid <= 0; w_on <= 0; v_on <= 0; fifo_in <= 0; fifo_out <= 0; stored <= 0;
      dfifo_in <= 0; dfifo_out <= 0; dstored <= 0; dflight <= 0; reads <= 0; kind_in <= 0; kind_out <= 0;
    end
  end
endmodule
