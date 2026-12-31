// scanout's 32-bit port served from whole memory lines. Contract: docs/video/display138.md
// The CPU clock only. The first request of a picture line reads all of it, later ones come from the buffer.
// scanout asks for the next part of a line in the clock after the last word; any later request starts a line.
module scan_fetch #(
  parameter logic [26:0] FB_BASE = 27'h7F80000       // framebuffer, 512 KiB, aligned to its size
) (
  input  logic         clk, rst_n,
  input  logic         enable, depth2,               // depth2: static while enabled
  // scanout
  input  logic         req,
  output logic         gnt,
  input  logic [20:0]  addr,                         // word address in the framebuffer, a multiple of 8
  input  logic [3:0]   len,
  output logic         rvalid,
  output logic [31:0]  rdata,
  // memory, reads only
  output logic         m_valid,
  input  logic         m_ready,
  output logic [26:5]  m_addr,
  input  logic         m_rvalid,
  input  logic [255:0] m_rdata
);
  logic [255:0] buffer[16];
  logic [13:0] next;                                 // line in the framebuffer, wraps inside it
  logic [3:0] todo;                                  // reads of this picture line not yet sent
  logic [3:0] fill;                                  // lines in the buffer
  logic [4:0] flight, skip;                          // reads not yet answered, answers to drop
  logic [6:0] word;                                  // next word of the picture line
  logic [3:0] left;                                  // words owed to scanout
  logic after;                                       // scanout saw the last word one clock ago
  logic junk;                                        // switched off: owed words are not waited for

  assign gnt = req && left == 0;
  wire new_line = gnt && !after && enable;
  wire drop = !enable || new_line;                   // everything asked before is old
  wire load = !drop && todo != 0 && (!m_valid || m_ready);
  wire [4:0] flight_next = flight + 5'(load) - 5'(m_rvalid);
  wire give = left != 0 && (junk || !enable || word[6:3] < fill);

  always_ff @(posedge clk) if (m_rvalid && skip == 0) buffer[fill] <= m_rdata;

  always_ff @(posedge clk) begin
    if (m_ready) m_valid <= 0;                       // a request is never withdrawn
    if (load) begin
      m_valid <= 1; m_addr <= FB_BASE[26:5] + 22'(next); next <= next + 14'd1; todo <= todo - 4'd1;
    end
    flight <= flight_next;
    if (m_rvalid) begin
      if (skip != 0) skip <= skip - 5'd1; else fill <= fill + 4'd1;
    end
    rvalid <= give;
    rdata <= buffer[word[6:3]][255 - 32*word[2:0] -: 32];
    if (give) begin word <= word + 7'd1; left <= left - 4'd1; end
    if (gnt) left <= len;
    after <= rvalid && left == 0;
    if (new_line) begin
      next <= addr[16:3]; todo <= depth2 ? 4'd10 : 4'd5; word <= 0; junk <= 0;
    end
    if (!enable) begin todo <= 0; junk <= 1; end
    if (drop) begin skip <= flight_next; fill <= 0; end
    if (!rst_n) begin
      m_valid <= 0; todo <= 0; fill <= 0; flight <= 0; skip <= 0; left <= 0; rvalid <= 0; after <= 0; junk <= 1;
    end
  end
endmodule
