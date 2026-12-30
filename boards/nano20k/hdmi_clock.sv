// Pixel clocks. The serializers and the divider leave reset while their fast clock is
// stopped, so that all start on the same edge of it. The tool cannot route their reset
// release within one 371 MHz period.
module hdmi_clock(
  input logic clk, fast, lock,           // clk: any slow running clock
  output wire ser_clk, pix_clk, output logic ser_reset
);
  logic [4:0] step = 0; logic stop = 1;
  initial ser_reset = 1;
  always_ff @(posedge clk or negedge lock)
    if (!lock) begin step <= 0; stop <= 1; ser_reset <= 1; end
    else begin
      if (step != 31) step <= step + 1'b1;
      if (step == 15) ser_reset <= 0;      // the clock has been stopped for long
      if (step == 30) stop <= 0;
    end
  DHCEN gate(.CLKIN(fast), .CE(stop), .CLKOUT(ser_clk));     // CE high stops the clock
  CLKDIV #(.DIV_MODE("5")) pix_div(.HCLKIN(ser_clk), .RESETN(!ser_reset), .CALIB(1'b0), .CLKOUT(pix_clk));
endmodule
