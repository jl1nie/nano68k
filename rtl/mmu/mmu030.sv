// Translation only. The descriptor bus is independent of final CPU data.
module mmu030 (
  input logic clk, reset, valid, wr, rmw,
  input logic probe,                        // PTEST level 7 instead of an access
  input logic [31:0] va,
  input logic [2:0] fc,
  output logic ready, done, ci,
  output logic [31:0] pa,
  output logic [2:0] status,
  output logic [15:0] mmusr,                // with done of a probe
  input logic cfg_we, flush, flush_slot,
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
  logic wr_q, rmw_q, probe_q;
  logic crp_ok, srp_ok;
  wire idle, cfg_flush, tt_ci, direct;
  wire [31:0] tc, tt0, tt1, cached_pa;
  wire [63:0] crp, srp;
  wire [1:0] tt_hit;
  wire lookup, start, fill, response, allow, violation, cached_ci;
  wire walk_done, wp, modified, page_ci, second;
  wire [2:0] walk_status;
  wire [19:0] ppn;
  wire accept = ready && valid;
  wire bypass = !probe_q && (!tc[31] || fc_q == 7 || |tt_hit);
  // 4 KiB pages, 10+10 bits; bit 25 gives supervisor accesses their own root.
  // Roots must be short tables without a limit. Bit 9 has no meaning on a 68030.
  function automatic logic root_ok(input logic [63:0] r);
    return (r[63:48] == 16'h7fff || r[63:48] == 16'h8000) && (r[47:32] & 16'hfdff) == 2 && r[3:0] == 0;
  endfunction
  wire use_srp = tc[25] && fc_q[2];
  wire supported = (tc & 32'hfdffffff) == 32'h80c0aa00 && (use_srp ? srp_ok : crp_ok);
  // No configuration write can coincide with an accepted access, so these are current.
  always_ff @(posedge clk) begin crp_ok <= root_ok(crp); srp_ok <= root_ok(srp); end
  wire table_error = walk_status == 3, bad = walk_status == 1 || table_error;
  assign mmusr = {table_error, 3'b0, wp, bad, modified && !bad, 7'b0, second, !second};
  assign cfg_ready = idle && !reset;
  assign ready = cfg_ready && !cfg_we && !flush && !flush_slot;
  assign pa = direct ? va_q : cached_pa;
  assign ci = direct ? tt_ci : cached_ci;

  always_ff @(posedge clk) begin
    if (accept) begin
      va_q <= va;
      wr_q <= wr || rmw;
      rmw_q <= rmw;
      probe_q <= probe;
      fc_q <= fc;
    end
  end

  mmu_registers regs (
    .clk, .reset, .we(cfg_ready && cfg_we), .fd(1'b0), .sel, .wdata, .rdata,
    .status_we(1'b0), .status_in(16'b0), .mmusr(), .srp,
    .tc, .crp, .tt0, .tt1, .flush(cfg_flush));
  transparent_translation tt (
    .va(va_q), .fc(fc_q), .wr(wr_q), .rmw(rmw_q),
    .tt0, .tt1, .hit(tt_hit), .ci(tt_ci));
  mmu_control control (
    .clk, .reset, .accept, .bypass, .supported, .probe(probe_q), .response, .allow, .violation,
    .walk_done, .walk_status, .idle, .lookup, .start, .fill, .done, .direct, .status);
  atc cache (
    .clk, .reset, .flush(cfg_flush || (flush && cfg_ready)), .flush_slot(flush_slot && cfg_ready), .fill, .lookup,
    .wr(accept ? wr || rmw : wr_q), .va(idle ? va : va_q), .fc(idle ? fc : fc_q),
    .ppn, .wp, .modified, .ci(page_ci), .response, .hit(), .allow, .violation, .update_m(),
    .pa(cached_pa), .pa_ci(cached_ci));
  table_walker walker (
    .clk, .reset, .start, .wr(wr_q), .probe(probe_q), .va(va_q), .root(use_srp ? srp[31:0] : crp[31:0]),
    .busy(), .done(walk_done), .status(walk_status), .ppn, .wp, .modified, .second,
    .ci(page_ci), .req, .we, .addr, .wdata(desc_out), .ack, .err, .rdata(desc_in));
endmodule
