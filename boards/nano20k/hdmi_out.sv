// Nano 20K DVI output stage: three data lanes and a clock lane, 10:1 DDR.
// ser_clk is five times pix_clk and both come from hdmi_clock.
module hdmi_out(
  input logic pix_clk, ser_clk, reset, input logic [3:0] ser_reset, input logic de, hsync, vsync, input logic [7:0] gray,
  output wire tmds_clk_p, tmds_clk_n, output wire [2:0] tmds_d_p, tmds_d_n
);
  logic [9:0] lane [0:3];
  wire [3:0] serial;
  tmds_encoder blue (.clk(pix_clk), .reset, .de, .ctl({vsync, hsync}), .data(gray), .q(lane[0]));
  tmds_encoder green(.clk(pix_clk), .reset, .de, .ctl(2'b00), .data(gray), .q(lane[1]));
  // Gray data makes red identical to green.
  assign lane[2] = lane[1];
  assign lane[3] = 10'b0000011111;
  for (genvar i = 0; i < 4; i++) begin : g_ser
    OSER10 ser(.Q(serial[i]), .D0(lane[i][0]), .D1(lane[i][1]), .D2(lane[i][2]),
               .D3(lane[i][3]), .D4(lane[i][4]), .D5(lane[i][5]), .D6(lane[i][6]),
               .D7(lane[i][7]), .D8(lane[i][8]), .D9(lane[i][9]),
               .PCLK(pix_clk), .FCLK(ser_clk), .RESET(ser_reset[i]));
  end
  ELVDS_OBUF out_d0(.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
  ELVDS_OBUF out_d1(.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
  ELVDS_OBUF out_d2(.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
  ELVDS_OBUF out_ck(.I(serial[3]), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule
