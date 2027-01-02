// The device model behind the Nano pin delays. Times are relative to the
// controller's register clock and come from the routed design; see docs/memory/sdram.md.
`timescale 1ns/1ps
module sdram_board #(parameter int CLK_KHZ = 64800) (
  input logic clk, cke, cs_n, ras_n, cas_n, we_n, input logic [3:0] dqm, input logic [1:0] ba,
  input logic [10:0] a, input logic [31:0] dq_o, dq_oe, output logic [31:0] dq_i
);
  localparam real PHASE = (CLK_KHZ > 70000 ? 225.0 : 247.5)/360.0 * 1000000.0/CLK_KHZ;
  real t_out, t_clk, t_in;
  initial if ($test$plusargs("fast")) begin t_out=0.9; t_clk=2.6; t_in=1.4; end
          else begin t_out=3.9; t_clk=3.4; t_in=2.4; end
  // Nonblocking assignments give transport delay.
  logic ram_clk=0; logic [4:0] cmd=5'h1f; logic [16:0] adr=0; logic [31:0] o=0, oe=0;
  always @(clk) ram_clk <= #(PHASE+t_clk) clk;
  always @(cke or cs_n or ras_n or cas_n or we_n) cmd <= #(t_out) {cke,cs_n,ras_n,cas_n,we_n};
  always @(dqm or ba or a) adr <= #(t_out) {dqm,ba,a};
  always @(dq_o) o <= #(t_out) dq_o;
  always @(dq_oe) oe <= #(t_out) dq_oe;
  wire [31:0] dq;
  for (genvar i=0;i<32;i++) assign dq[i] = oe[i] ? o[i] : 1'bz;
  always @(dq) dq_i <= #(t_in) dq;
  sdram_model ram(.clk(ram_clk), .cke(cmd[4]), .cs_n(cmd[3]), .ras_n(cmd[2]), .cas_n(cmd[1]), .we_n(cmd[0]),
                  .dqm(adr[16:13]), .ba(adr[12:11]), .a(adr[10:0]), .dq(dq));
endmodule
