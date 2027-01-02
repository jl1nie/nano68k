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
