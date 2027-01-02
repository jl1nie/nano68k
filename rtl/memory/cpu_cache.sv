// Unified write-through cache and one-entry write buffer. Contract: docs/memory/cache.md
module cpu_cache #(
  parameter bit ENABLE = 1,
  // The framebuffer, which BitBLT writes behind the CPU's back (docs/video/blit20.md): byte address, aligned to its size.
  parameter logic [22:0] FB_BASE = 23'h7C0000,
  parameter int FB_BYTES = 'h40000
) (
  input logic clk, reset,
  input logic purge,                 // pulse: remove the framebuffer line
  output logic purging,              // until it is gone
  // CPU physical side. The access is held until ack; ack and rdata are combinational.
  input logic [1:0] state, input logic sel, input logic [22:1] addr,
  input logic uds_n, lds_n, input logic [15:0] wdata,
  output logic [15:0] rdata, output logic ack, output logic drained,
  // cpu_sdram side
  output logic [1:0] m_state, output logic [22:1] m_addr, output logic m_uds_n, m_lds_n,
  output logic [15:0] m_wdata, input logic m_done, input logic [31:0] m_word
);
  logic [11:0] tags [0:1023];
  logic [7:0] d3 [0:1023], d2 [0:1023], d1 [0:1023], d0 [0:1023];
  logic [11:0] tag_q; logic [31:0] line_q;
  logic [9:0] index_q, clear; logic fresh, clearing;
  wire [9:0] index = addr[11:2];

  typedef enum logic [1:0] {IDLE, READ, WRITE} state_t;
  state_t st;
  wire rd = sel && !state[0];
  wire wr = sel && state == 2'b11;
  wire known = fresh && index_q == index;  // the lookup belongs to this access
  wire hit = known && ENABLE && tag_q == {1'b1, addr[22:12]};
  wire free = st == IDLE || (st == WRITE && m_done);
  wire filled = st == READ && m_done;
  wire take = wr && known && free;
  wire miss = rd && known && !hit && free;
  assign ack = (rd && hit && st != READ) || filled || take;
  assign drained = st == IDLE;
  wire [31:0] source = filled ? m_word : line_q;
  assign rdata = addr[1] ? source[15:0] : source[31:16];

  // At most one line of the framebuffer is present: line_at remembers where. Filling another removes it, and so does
  // purge, once no read is on its way. Removal takes one clock of the clearing logic, so a hit is decided as before.
  localparam int FB_BITS = $clog2(FB_BYTES);
  wire framebuffer = addr[22:FB_BITS] == FB_BASE[22:FB_BITS];
  logic line_kept, forget, single, dropping;   // single: clearing one line; dropping: because of purge
  logic [9:0] line_at;
  wire replace = filled && framebuffer && line_kept && line_at != index;
  wire remove = forget && st != READ && !clearing;
  assign purging = forget || dropping;

  // Data lanes: a fill writes all, a store hit writes its own.
  wire store = take && hit;
  wire [3:0] we = {4{filled}} | ({4{store}} & (addr[1] ? {2'b00, !uds_n, !lds_n} : {!uds_n, !lds_n, 2'b00}));
  wire [31:0] din = filled ? m_word : {wdata, wdata};
  always_ff @(posedge clk) begin if (we[3]) d3[index] <= din[31:24]; line_q[31:24] <= d3[index]; end
  always_ff @(posedge clk) begin if (we[2]) d2[index] <= din[23:16]; line_q[23:16] <= d2[index]; end
  always_ff @(posedge clk) begin if (we[1]) d1[index] <= din[15:8];  line_q[15:8]  <= d1[index]; end
  always_ff @(posedge clk) begin if (we[0]) d0[index] <= din[7:0];   line_q[7:0]   <= d0[index]; end
  wire [9:0] tag_at = clearing ? clear : index;
  always_ff @(posedge clk) begin
    if (clearing || filled) tags[tag_at] <= clearing ? 12'b0 : {1'b1, addr[22:12]};
    tag_q <= tags[tag_at];
  end

  always_ff @(posedge clk) begin
    index_q <= index;
    fresh <= !clearing && !filled && !store;   // a lookup beside a write is not used
    if (clearing) begin clear <= clear + 1'b1; if (single || &clear) begin clearing <= 0; single <= 0; end end
    dropping <= remove && line_kept;
    if (filled && framebuffer) begin line_kept <= 1; line_at <= index; end
    if (remove) begin forget <= 0; line_kept <= 0; end
    if (replace || (remove && line_kept)) begin clearing <= 1; single <= 1; clear <= line_at; end
    if (purge) forget <= 1;
    if (take || miss) begin
      m_state <= state; m_addr <= addr; m_uds_n <= uds_n; m_lds_n <= lds_n; m_wdata <= wdata;
      st <= take ? WRITE : READ;
    end else if (m_done) begin m_state <= 2'b01; st <= IDLE; end
    if (reset) begin st <= IDLE; m_state <= 2'b01; clearing <= 1; clear <= 0; fresh <= 0;
      line_kept <= 0; forget <= 0; single <= 0; dropping <= 0; end
  end
endmodule
