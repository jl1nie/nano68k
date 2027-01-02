// T2, test picture. Contract: docs/system/console138k.md, Test circuits. Build: scripts/console138k.sh picture
// Serial port and counters run on the 50 MHz input, so a missing pixel clock shows as lock=0 or frames that stand.
module picture #(
  parameter int SECOND = 50_000_000,          // clocks of clk between two reports (smaller in the bench)
  parameter int DIVISOR = 434,                // 115,200 baud
  parameter int BUILD = 0
) (
  input  logic clk,                           // 50 MHz
  input  logic uart_rx,
  output logic uart_tx,
  output logic hdmi_5v,                       // K14: the monitor sees nothing without it
  output wire  tmds_clk_p, tmds_clk_n,
  output wire  [2:0] tmds_d_p, tmds_d_n
);
  assign hdmi_5v = 1'b1;

  logic [15:0] por = '0;
  always_ff @(posedge clk) if (!por[15]) por <= por + 16'd1;
  wire reset = !por[15];

  wire pix_clk, ser_clk, fast_clk, lock, ser_reset;
  tc_pll_video pll_video(.clkin(clk), .pix_clk(), .ser_clk(fast_clk), .lock);   // the pixel clock is divided below
  tc_video_clock video_clock(.clk, .fast(fast_clk), .lock(lock && !reset), .ser_clk, .pix_clk, .ser_reset);

  // Pixel reset: at once when the serialisers are in reset, released in pix_clk.
  wire async_reset = ser_reset;
  (* syn_preserve = 1 *) logic [3:0] pix_s = '1;
  always_ff @(posedge pix_clk or posedge async_reset)
    if (async_reset) pix_s <= '1; else pix_s <= {pix_s[2:0], 1'b0};
  wire pix_reset = pix_s[3];

  // ---- direction, from the serial port; 2 FF, and two equal samples in a row before it counts
  logic [1:0] turn = 2'd0;
  (* syn_preserve = 1 *) logic [1:0] turn_a, turn_b;
  logic [1:0] turn_c, turn_pix = 2'd0;
  always_ff @(posedge pix_clk) begin
    turn_a <= turn; turn_b <= turn_a; turn_c <= turn_b;
    if (turn_b == turn_c) turn_pix <= turn_c;
  end

  wire de, hsync, vsync, frame; wire [7:0] gray;
  tc_pattern pattern(.pix_clk, .reset(pix_reset), .turn(turn_pix), .de, .hsync, .vsync, .gray, .frame);
  tc_hdmi_tx tx(.pix_clk, .ser_clk, .ser_reset, .reset(pix_reset), .de, .hsync, .vsync, .gray,
    .tmds_clk_p, .tmds_clk_n, .tmds_d_p, .tmds_d_n);

  // ---- clk domain: frames counted from the toggle, one report a second
  (* syn_preserve = 1 *) logic [2:0] frame_s;
  (* syn_preserve = 1 *) logic [1:0] lock_s;
  logic [31:0] count, frames;
  logic report;
  wire rx_valid; wire [7:0] rx_byte;
  always_ff @(posedge clk) begin
    frame_s <= {frame_s[1:0], frame}; lock_s <= {lock_s[0], lock};
    // a reset of the pixel side moves the toggle back: not a frame
    if (frame_s[2] != frame_s[1] && lock_s[1]) frames <= frames + 32'd1;
    report <= 1'b0;
    if (count == 32'(SECOND - 1)) begin count <= '0; report <= 1'b1; end else count <= count + 32'd1;
    if (rx_valid) case (rx_byte)
      8'h00, "0": turn <= 2'd0;
      8'h01, "1": turn <= 2'd1;
      8'h02, "2": turn <= 2'd2;
      default: ;
    endcase
    if (reset) begin count <= '0; frames <= '0; report <= 1'b0; turn <= 2'd0; end
  end

  localparam TEXT = {"T2 picture, build ", 8'h80, " lock=", 8'h81, " frames=", 8'h82, " turn=", 8'h83, "\015\012"};
  wire [3:0][31:0] val = {32'(turn), frames, 32'(lock_s[1]), 32'(BUILD)};
  tc_console #(.DIVISOR(DIVISOR), .LEN($bits(TEXT) / 8), .TEXT(TEXT), .NVAL(4), .ECHO(1'b0)) console(.clk, .reset,
    .rxd(uart_rx), .txd(uart_tx), .report, .val, .rx_valid, .rx_byte, .framing(), .overrun(), .dropped());
endmodule

// Serial and pixel clock for the serialisers, as on the Nano (boards/nano20k/hdmi_clock.sv). The serialisers and the
// divider leave reset while their fast clock is stopped, so that all four start on the same edge of it and keep one
// phase to pix_clk: a reset released while it runs would have to arrive within 1.3 ns, which routing does not give.
module tc_video_clock (
  input logic clk, fast, lock,                // clk: any slow running clock
  output wire ser_clk, pix_clk,
  output logic ser_reset
);
  logic [4:0] step = '0;
  logic stop = 1'b1;
  initial ser_reset = 1'b1;
  always_ff @(posedge clk or negedge lock)
    if (!lock) begin step <= '0; stop <= 1'b1; ser_reset <= 1'b1; end
    else begin
      if (step != 5'd31) step <= step + 5'd1;
      if (step == 5'd15) ser_reset <= 1'b0;   // the clock has been stopped for long
      if (step == 5'd30) stop <= 1'b0;
    end
  DHCE gate(.CLKIN(fast), .CEN(stop), .CLKOUT(ser_clk));        // CEN high stops the clock
  CLKDIV #(.DIV_MODE("5")) pix_div(.HCLKIN(ser_clk), .RESETN(!ser_reset), .CALIB(1'b0), .CLKOUT(pix_clk));
endmodule

// DVI output: rtl/video/tmds_encoder.sv, 10:1 with OSER10, differential outputs. Bit 0 is sent first.
// Lane 0 is blue and carries the syncs; gray data makes red (2) the same as green (1). The clock lane is serialised
// like the data, so all four have one delay.
module tc_hdmi_tx (
  input logic pix_clk, ser_clk, ser_reset,      // from tc_video_clock
  input logic reset,
  input logic de, hsync, vsync, input logic [7:0] gray,
  output wire tmds_clk_p, tmds_clk_n,
  output wire [2:0] tmds_d_p, tmds_d_n
);
  wire [9:0] lane [0:3];
  wire [9:0] blue, green;
  tmds_encoder enc_blue (.clk(pix_clk), .reset, .de, .ctl({vsync, hsync}), .data(gray), .q(blue));
  tmds_encoder enc_green(.clk(pix_clk), .reset, .de, .ctl(2'b00), .data(gray), .q(green));
  assign lane[0] = blue;
  assign lane[1] = green;
  assign lane[2] = green;
  assign lane[3] = 10'b0000011111;

  wire [3:0] serial;
  for (genvar i = 0; i < 4; i++) begin : g_ser
    OSER10 ser(.Q(serial[i]), .D0(lane[i][0]), .D1(lane[i][1]), .D2(lane[i][2]), .D3(lane[i][3]), .D4(lane[i][4]),
      .D5(lane[i][5]), .D6(lane[i][6]), .D7(lane[i][7]), .D8(lane[i][8]), .D9(lane[i][9]),
      .PCLK(pix_clk), .FCLK(ser_clk), .RESET(ser_reset));
  end
  ELVDS_OBUF out_d0(.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
  ELVDS_OBUF out_d1(.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
  ELVDS_OBUF out_d2(.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
  ELVDS_OBUF out_ck(.I(serial[3]), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule
