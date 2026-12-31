// The 138K's display: registers, scanout in mode 0 and its line fetch. Contract: docs/video/display138.md
// Registers as in that document, without BitBLT: its status bits read 0 and its offsets are bus errors.
module display #(
  parameter logic [26:0] FB_BASE = 27'h7F80000      // framebuffer, 512 KiB, aligned to its size
) (
  input  logic        clk, rst_n, dev_reset,        // dev_reset: the CPU's RESET instruction
  input  logic        sel, we,                      // sel: an access to this device, held until ack or err
  input  logic [11:0] addr,
  input  logic [3:0]  be,
  input  logic [31:0] wdata,
  output logic        ack, err,
  output logic [31:0] rdata,
  output logic        irq,
  // picture; pix_reset is synchronous to pix_clk
  input  logic        pix_clk, pix_reset,
  output logic        de, hsync, vsync,
  output logic [7:0]  gray,
  // memory, reads only
  output logic        m_valid,
  input  logic        m_ready,
  output logic [26:5] m_addr,
  input  logic        m_rvalid,
  input  logic [255:0] m_rdata
);
  localparam logic [31:0] ID = 32'h4E38_5644, SIZE = 32'h0008_0000;

  // ---- registers
  logic on, two, framed, late, late_was;
  logic [18:7] start;
  logic [31:0] palette, frames;
  logic [2:0] inten;                                // STATUS bits 4, 1 and 0
  wire taken, underrun;
  wire first = sel && !ack && !err, bad = be != 4'hF || addr[11:5] != 0;
  wire go = first && !bad, wr = go && we;
  wire clear = wr && addr[4:2] == 3'd4;
  wire frame = taken && enable;                     // a frame has started: START is read
  wire framed_next = frame || (framed && !(clear && wdata[0]));
  wire late_next = (underrun && !late_was) || (late && !(clear && wdata[1]));
  wire [2:0] inten_next = wr && addr[4:2] == 3'd5 ? {wdata[4], wdata[1:0]} : inten;

  always_ff @(posedge clk) begin
    ack <= first && !bad;
    err <= first && bad;
    case (addr[4:2])
      3'd0: rdata <= ID;
      3'd1: rdata <= {30'd0, two, on};
      3'd2: rdata <= {13'd0, start, 7'd0};
      3'd3: rdata <= palette;
      3'd4: rdata <= {30'd0, late, framed};
      3'd5: rdata <= {27'd0, inten[2], 2'd0, inten[1:0]};
      3'd6: rdata <= frames;
      3'd7: rdata <= SIZE;
    endcase
    if (wr) case (addr[4:2])
      3'd1: {two, on} <= wdata[1:0];
      3'd2: start <= wdata[18:7];
      3'd3: palette <= wdata;
      default: ;
    endcase
    framed <= framed_next;
    late <= late_next;
    late_was <= underrun;
    inten <= inten_next;
    // From the values being written: a masked or cleared interrupt is gone with the acknowledge.
    irq <= (framed_next && inten_next[0]) || (late_next && inten_next[1]);
    if (frame) frames <= frames + 32'd1;
    if (!rst_n || dev_reset) begin
      ack <= 0; err <= 0; irq <= 0; on <= 0; two <= 0; start <= 0; palette <= 0;
      framed <= 0; late <= 0; inten <= 0; frames <= 0;
    end
    if (!rst_n) late_was <= 0;
  end

  // ---- depth and palette change only while scanout is off, long enough in both clock domains:
  // 64 clocks of 25 to 34 MHz are 1.9 to 2.6 us, far more than four clocks of either.
  logic enable, two_now;
  logic [31:0] palette_now;
  logic [6:0] quiet;                                // clocks since enable fell or the values changed
  wire settled = quiet[6];
  wire differs = two != two_now || palette != palette_now;

  always_ff @(posedge clk) begin
    if (!settled) quiet <= quiet + 7'd1;
    if (enable) begin
      if (!on || differs) begin enable <= 0; quiet <= 0; end
    end else if (settled) begin
      if (differs) begin two_now <= two; palette_now <= palette; quiet <= 0; end
      else if (on) enable <= 1;
    end
    if (!rst_n) begin enable <= 0; quiet <= 0; two_now <= 0; palette_now <= 0; end
  end

  // ---- scanout. A restart resets its memory side, so its pixel side has to be reset with it.
  (* syn_preserve = 1 *) logic [1:0] reset_s;
  always_ff @(posedge pix_clk) reset_s <= {reset_s[0], !rst_n};

  wire req, gnt, rvalid; wire [20:0] word_addr; wire [3:0] len; wire [31:0] word;
  scanout scan(.pix_clk, .pix_reset(pix_reset || reset_s[1]), .mem_clk(clk), .mem_reset(!rst_n), .enable, .mode(1'b0),
    .depth2(two_now), .base({4'd0, start, 5'd0}), .palette(palette_now), .underrun, .base_taken(taken),
    .req, .gnt, .addr(word_addr), .len, .rvalid, .rdata(word), .de, .hsync, .vsync, .gray);
  scan_fetch #(.FB_BASE(FB_BASE)) fetch(.clk, .rst_n, .enable, .depth2(two_now), .req, .gnt, .addr(word_addr), .len, .rvalid,
    .rdata(word), .m_valid, .m_ready, .m_addr, .m_rvalid, .m_rdata);
endmodule
