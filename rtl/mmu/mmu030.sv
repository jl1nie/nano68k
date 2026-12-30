// Translation only. The descriptor bus is independent of final CPU data.
module mmu030 (
  input logic clk, reset, valid, wr,
  input logic [31:0] va,
  input logic [2:0] fc,
  output logic ready, done, ci,
  output logic [31:0] pa,
  output logic [2:0] status,
  input logic cfg_we, flush,
  input logic [4:0] sel,
  input logic [63:0] wdata,
  output logic cfg_ready,
  output logic [63:0] rdata,
  output logic req, we,
  output logic [31:0] addr, desc_out,
  input logic ack, err,
  input logic [31:0] desc_in
);
  logic [31:0] va_q;
  logic [2:0] fc_q;
  logic wr_q;
  wire idle, cfg_flush, tt_ci, direct;
  wire [31:0] tc, tt0, tt1, cached_pa;
  wire [63:0] crp;
  wire [1:0] tt_hit;
  wire lookup, start, fill, response, allow, violation, cached_ci;
  wire walk_done, wp, modified, page_ci;
  wire [2:0] walk_status;
  wire [19:0] ppn;
  wire accept = ready && valid;
  wire bypass = !tc[31] || fc_q == 7 || |tt_hit;
  wire supported = tc == 32'h80c0aa00 && crp[63:32] == 32'h7fff0002 &&
                   crp[3:0] == 0;
  assign cfg_ready = idle && !reset;
  assign ready = cfg_ready && !cfg_we && !flush;
  assign pa = direct ? va_q : cached_pa;
  assign ci = direct ? tt_ci : cached_ci;

  always_ff @(posedge clk) begin
    if (accept) begin
      va_q <= va;
      wr_q <= wr;
      fc_q <= fc;
    end
  end

  mmu_registers regs (
    .clk, .reset, .we(cfg_ready && cfg_we), .fd(1'b0), .sel, .wdata, .rdata,
    .status_we(1'b0), .status_in(16'b0), .mmusr(), .srp(),
    .tc, .crp, .tt0, .tt1, .flush(cfg_flush));
  transparent_translation tt (
    .va(va_q), .fc(fc_q), .wr(wr_q), .rmw(1'b0),
    .tt0, .tt1, .hit(tt_hit), .ci(tt_ci));
  mmu_control control (
    .clk, .reset, .accept, .bypass, .supported, .response, .allow, .violation,
    .walk_done, .walk_status, .idle, .lookup, .start, .fill, .done, .direct, .status);
  atc cache (
    .clk, .reset, .flush(cfg_flush || (flush && cfg_ready)), .fill, .lookup,
    .wr(accept ? wr : wr_q), .va(accept ? va : va_q), .fc(accept ? fc : fc_q),
    .ppn, .wp, .modified, .ci(page_ci), .response, .hit(), .allow, .violation, .update_m(),
    .pa(cached_pa), .pa_ci(cached_ci));
  table_walker walker (
    .clk, .reset, .start, .wr(wr_q), .va(va_q), .root(crp[31:0]),
    .busy(), .done(walk_done), .status(walk_status), .ppn, .wp, .modified,
    .ci(page_ci), .req, .we, .addr, .wdata(desc_out), .ack, .err, .rdata(desc_in));
endmodule
