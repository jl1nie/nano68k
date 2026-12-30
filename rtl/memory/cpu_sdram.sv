// TG68K physical bus to the SDRAM controller's CPU port. Contract: docs/memory/cpu-bus.md
module cpu_sdram(
  input logic cpu_clk, mem_clk, cpu_reset, mem_reset,
  // cpu_clk domain
  input logic [1:0] state, input logic sel, input logic [22:1] addr,
  input logic uds_n, lds_n, input logic [15:0] wdata,
  output logic [15:0] rdata, output logic done,
  // mem_clk domain
  output logic c_req, c_we, output logic [20:0] c_addr, output logic [3:0] c_be,
  output logic [31:0] c_wdata, input logic c_gnt, c_rvalid, input logic [31:0] c_rdata
);
  typedef enum logic [1:0] {IDLE, REQ, READ, FIN} state_t;
  state_t st;
  logic tick, tick_d, half, valid;
  logic [2:0] after;                       // after[2]: the next mem_clk edge is a cpu_clk edge
  logic [20:0] tag;
  logic [31:0] word;
  wire first = tick != tick_d;             // first mem_clk edge after a cpu_clk edge
  wire access = sel && state != 2'b01 && !done;
  wire write = state == 2'b11;
  wire hit = valid && tag == addr[22:2];

  // The access finishes at this mem_clk edge or has already done so.
  wire arriving = st == READ && c_rvalid;
  wire finished = st == FIN || arriving || (st == REQ && c_we && c_gnt);
  wire [31:0] source = arriving ? c_rdata : word;

  always_ff @(posedge cpu_clk) begin
    tick <= !tick;
    done <= finished;
    rdata <= half ? source[15:0] : source[31:16];
    if (cpu_reset) begin tick <= 0; done <= 0; end
  end

  // Write data leaves the CPU late in the first memory clock, so it is taken half a
  // CPU cycle in. The CPU holds it until done, so repeated captures are harmless.
  always_ff @(negedge cpu_clk) c_wdata <= {wdata, wdata};

  always_ff @(posedge mem_clk) begin
    tick_d <= tick;
    after <= {after[1:0], first};
    case (st)
      IDLE: if (first && access) begin
        half <= addr[1];
        c_we <= write; c_addr <= addr[22:2];
        c_be <= addr[1] ? {2'b00, !uds_n, !lds_n} : {!uds_n, !lds_n, 2'b00};
        if (write && hit) valid <= 0;
        if (!write && hit) st <= FIN;
        else begin c_req <= !write; st <= REQ; end
      end
      REQ: begin
        c_req <= !c_gnt;                     // a write asks from here, once its data is held
        if (c_gnt) st <= !c_we ? READ : after[2] ? IDLE : FIN;
      end
      READ: if (c_rvalid) begin
        word <= c_rdata; tag <= c_addr; valid <= 1;
        st <= after[2] ? IDLE : FIN;
      end
      FIN: if (after[2]) st <= IDLE;
    endcase
    if (mem_reset) begin
      st <= IDLE; c_req <= 0; valid <= 0; tick_d <= 0; after <= 0;
    end
  end
endmodule
