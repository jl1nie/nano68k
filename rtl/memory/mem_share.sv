// The 138K's memory port shared by display (port 0), L2 (1) and BitBLT (2). Contract: docs/video/display138.md
// Every port is like L2's memory port. Display first, then L2 and BitBLT in turn. At most 8 reads are outstanding;
// they are answered in order, at the earliest one clock after their request.
module mem_share (
  input  logic              clk, rst_n,
  input  logic [2:0]        s_valid,
  output logic [2:0]        s_ready,
  input  logic [2:0]        s_write,
  input  logic [2:0][26:5]  s_addr,
  input  logic [2:0][255:0] s_wdata,
  input  logic [2:0][31:0]  s_be,
  output logic [2:0]        s_rvalid,
  output logic [255:0]      s_rdata,                 // to all ports
  output logic              m_valid,
  input  logic              m_ready,
  output logic              m_write,
  output logic [26:5]       m_addr,
  output logic [255:0]      m_wdata,
  output logic [31:0]       m_be,
  input  logic              m_rvalid,
  input  logic [255:0]      m_rdata
);
  logic [1:0] owner[8], held;
  logic [2:0] head, tail;
  logic [3:0] reads;                                 // outstanding
  logic locked, blit_turn;

  wire [2:0] can = s_valid & (s_write | {3{reads != 4'd8}});
  // Whoever's turn it is is not overtaken, also not while its read waits for the limit.
  wire l2 = can[1] && !(blit_turn && s_valid[2]);
  wire blit = can[2] && !(!blit_turn && s_valid[1]);
  wire [1:0] pick = can[0] ? 2'd0 : l2 ? 2'd1 : 2'd2;
  wire [1:0] sel = locked ? held : pick;             // a request on its way is not changed
  wire sent = m_valid && m_ready;
  wire asked = sent && !m_write;

  assign m_valid = locked || can[0] || l2 || blit;
  assign m_write = s_write[sel];
  assign m_addr = s_addr[sel];
  assign m_wdata = s_wdata[sel];
  assign m_be = s_be[sel];
  assign s_ready = sent ? 3'b001 << sel : 3'b000;
  assign s_rvalid = m_rvalid ? 3'b001 << owner[head] : 3'b000;
  assign s_rdata = m_rdata;

  always_ff @(posedge clk) begin
    locked <= m_valid && !m_ready;
    held <= sel;
    if (sent && sel != 2'd0) blit_turn <= sel == 2'd1;
    if (asked) begin owner[tail] <= sel; tail <= tail + 3'd1; end
    if (m_rvalid) head <= head + 3'd1;
    reads <= reads + 4'(asked) - 4'(m_rvalid);
    if (!rst_n) begin locked <= 0; blit_turn <= 0; head <= 0; tail <= 0; reads <= 0; end
  end
endmodule
