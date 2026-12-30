// Fit audit top. The CPU is configured exactly as in m0_probe, but memory is
// external so one netlist can run every restart program. Interrupt, bus error
// and wait inputs stay live so their logic is counted. Not a board design.
module m0_audit(
  input logic clk, reset_n, ena, berr, input logic [2:0] ipl,
  input logic [15:0] rd,
  output logic [15:0] addr, wr,
  output logic high, nw, uds, lds,
  output logic [1:0] bus_state
);
  wire [31:0] full;
  assign addr = full[15:0];
  assign high = |full[31:16];
  TG68KdotC_Kernel cpu (
    .clk(clk), .nReset(reset_n), .clkena_in(ena), .data_in(rd),
    .IPL(ipl), .IPL_autovector(1'b1), .berr(berr),
    .CPU(2'b11), .CPU030(1'b1), .EC030(1'b0),
    .s21_en(1'b0), .long_ack(1'b0), .data_in_hi(16'b0),
    .addr_out(full), .data_write(wr), .busstate(bus_state),
    .nWr(nw), .nUDS(uds), .nLDS(lds));
endmodule
