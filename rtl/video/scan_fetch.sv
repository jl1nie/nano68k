// scanout's 32-bit port served from whole memory lines. Contract: docs/video/display138.md
// The CPU clock only. The first request of a picture line reads all of it, later ones come from the buffer.
// scanout asks for the next part of a line in the clock after the last word; any later request starts a line.
// A request with a step is the portrait picture's: eight reads, one for each word, passed on as they arrive.
module scan_fetch #(
  parameter logic [26:0] FB_BASE = 27'h7F80000       // framebuffer, 512 KiB, aligned to its size
) (
  input  logic         clk, rst_n,
  input  logic         enable, depth2,               // depth2: static while enabled
  // scanout
  input  logic         req,
  output logic         gnt,
  input  logic [20:0]  addr,                         // word address in the framebuffer, a multiple of 8 (portrait: 4)
  input  logic [3:0]   len,
  input  logic [5:0]   step,                         // 1: landscape; portrait: 24 or 48 words, 3 or 6 memory lines
  output logic         rvalid,
  output logic [127:0] rdata,                        // landscape: a word in bits 31:0; portrait: half a memory line
  // memory, reads only
  output logic         m_valid,
  input  logic         m_ready,
  output logic [26:5]  m_addr,
  input  logic         m_rvalid,
  input  logic [255:0] m_rdata
);
  // Distributed RAM: a 32-bit block RAM takes two places on the GW5AST, and 16 words fill a fraction of one.
  logic [255:0] buffer[16] /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [13:0] next;                                 // line in the framebuffer, wraps inside it
  logic [3:0] todo;                                  // reads of this picture line not yet sent
  logic [3:0] fill;                                  // lines in the buffer
  logic [4:0] flight, skip;                          // reads not yet answered, answers to drop
  logic [6:0] word;                                  // next word of the picture line
  logic [3:0] left;                                  // words owed to scanout
  logic after;                                       // scanout saw the last word one clock ago
  logic junk;                                        // switched off: owed words are not waited for

  logic turned, half;                                // the request in hand: portrait, and which half of each line
  logic [2:0] by;                                    // its memory lines from read to read
  assign gnt = req && left == 0;
  wire strided = gnt && step != 6'd1;
  wire new_line = gnt && !strided && !after && enable;
  wire drop = !enable || new_line;                   // everything asked before is old
  wire load = !drop && todo != 0 && (!m_valid || m_ready);
  wire [4:0] flight_next = flight + 5'(load) - 5'(m_rvalid);
  wire gone = junk || !enable;
  wire give = left != 0 && (gone || (turned ? m_rvalid && skip == 0 : word[6:3] < fill));

  always_ff @(posedge clk) if (m_rvalid && skip == 0) buffer[fill] <= m_rdata;

  always_ff @(posedge clk) begin
    if (m_ready) m_valid <= 0;                       // a request is never withdrawn
    if (load) begin
      m_valid <= 1; m_addr <= FB_BASE[26:5] + 22'(next); next <= next + (turned ? 14'(by) : 14'd1); todo <= todo - 4'd1;
    end
    flight <= flight_next;
    if (m_rvalid) begin
      if (skip != 0) skip <= skip - 5'd1; else fill <= fill + 4'd1;
    end
    rvalid <= give;
    if (turned) rdata <= half ? m_rdata[127:0] : m_rdata[255:128];
    else rdata <= 128'(buffer[word[6:3]][255 - 32*word[2:0] -: 32]);
    if (give) begin word <= word + 7'd1; left <= left - 4'd1; end
    if (gnt) begin left <= len; turned <= strided; end
    after <= rvalid && left == 0;
    if (new_line) begin
      next <= addr[16:3]; todo <= depth2 ? 4'd10 : 4'd5; word <= 0; junk <= 0;
    end
    if (strided) begin next <= addr[16:3]; todo <= 4'(len); half <= addr[2]; by <= step[5:3]; junk <= 0; end
    if (!enable) begin todo <= 0; junk <= 1; end
    if (drop) begin skip <= flight_next; fill <= 0; end
    if (!rst_n) begin
      m_valid <= 0; todo <= 0; fill <= 0; flight <= 0; skip <= 0; left <= 0; rvalid <= 0; after <= 0; junk <= 1;
      turned <= 0;
    end
  end
endmodule
