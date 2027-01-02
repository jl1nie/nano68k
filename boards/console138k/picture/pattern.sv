// The test picture of T2: 1280x720 at 60 Hz with the timing of rtl/video/scanout.sv mode 0, no memory.
// turn as in docs/video/portrait.md: 0 landscape, 1 the monitor is turned clockwise, 2 counterclockwise. The picture
// is drawn upright in its own coordinates (u to the right, v down), 1280x720 or 720x1280:
//   edge        one white pixel all round
//   "TOP n"     n is turn; letters of 5x7 dots of 16x16 pixels, from u=48, v=40
//   v 200..359  four bars of equal width, gray 00 55 AA FF from the left
//   v 400..655  lines one pixel wide: upright in the left half, level in the right half
//   elsewhere   gray 20
module tc_pattern (
  input  logic pix_clk, reset,
  input  logic [1:0] turn,                    // taken over at the start of each vertical blank
  output logic de, hsync, vsync,
  output logic [7:0] gray,
  output logic frame                          // toggles once a frame
);
  logic [10:0] cx;
  logic [9:0] cy;
  logic [1:0] dir;
  always_ff @(posedge pix_clk) begin
    if (cx == 11'd1649) begin cx <= '0; cy <= cy == 10'd749 ? 10'd0 : cy + 10'd1; end
    else cx <= cx + 11'd1;
    if (cx == 11'd0 && cy == 10'd720) begin dir <= turn; frame <= !frame; end
    if (reset) begin cx <= '0; cy <= 10'd720; dir <= 2'd0; frame <= 1'b0; end   // start in vertical blank
  end

  // ---- stage 1: position in the picture
  logic [10:0] u, v;
  logic de1, hs1, vs1, up;                     // up: 720 wide and 1280 high
  always_ff @(posedge pix_clk) begin
    up <= dir == 2'd1 || dir == 2'd2;
    case (dir)
      2'd1: begin u <= 11'd719 - 11'(cy); v <= cx; end
      2'd2: begin u <= 11'(cy); v <= 11'd1279 - cx; end
      default: begin u <= cx; v <= 11'(cy); end
    endcase
    de1 <= cx < 11'd1280 && cy < 10'd720;
    hs1 <= cx >= 11'd1390 && cx < 11'd1430;
    vs1 <= (cy > 10'd725 || (cy == 10'd725 && cx >= 11'd1390)) && (cy < 10'd730 || (cy == 10'd730 && cx < 11'd1390));
  end

  // ---- stage 2: the pixel
  wire [10:0] wide = up ? 11'd720 : 11'd1280, high = up ? 11'd1280 : 11'd720;
  wire edge_ = u == 0 || u == wide - 11'd1 || v == 0 || v == high - 11'd1;
  wire [10:0] tu = u - 11'd48, tv = v - 11'd40;
  wire text = u >= 11'd48 && u < 11'd688 && v >= 11'd40 && v < 11'd152;
  wire [2:0] cell_ = tu[9:7], col = tu[6:4], row = tv[6:4];
  logic [4:0] dots;
  always_comb begin
    dots = 5'b00000;
    case (cell_)
      3'd0: dots = row == 0 ? 5'b11111 : 5'b00100;                                       // T
      3'd1: dots = row == 0 || row == 6 ? 5'b01110 : 5'b10001;                           // O
      3'd2: dots = row == 0 || row == 3 ? 5'b11110 : row < 3 ? 5'b10001 : 5'b10000;      // P
      3'd4: case (dir)
        2'd1: dots = row == 1 ? 5'b01100 : row == 6 ? 5'b01110 : 5'b00100;               // 1
        2'd2: case (row)                                                                 // 2
          3'd0: dots = 5'b01110; 3'd1: dots = 5'b10001; 3'd2: dots = 5'b00001; 3'd3: dots = 5'b00010;
          3'd4: dots = 5'b00100; 3'd5: dots = 5'b01000; default: dots = 5'b11111;
        endcase
        default: case (row)                                                              // 0
          3'd0, 3'd6: dots = 5'b01110; 3'd2: dots = 5'b10011; 3'd3: dots = 5'b10101; 3'd4: dots = 5'b11001;
          default: dots = 5'b10001;
        endcase
      endcase
      default: ;
    endcase
  end
  wire [7:0] line_of_dots = {dots, 3'b000};
  wire ink = text && line_of_dots[3'd7 - col];
  wire [10:0] quarter = up ? 11'd180 : 11'd320;
  wire [1:0] bar = u < quarter ? 2'd0 : u < (quarter << 1) ? 2'd1 : u < (quarter << 1) + quarter ? 2'd2 : 2'd3;

  always_ff @(posedge pix_clk) begin
    {de, hsync, vsync} <= {de1, hs1, vs1};
    if (!de1) gray <= 8'd0;
    else if (edge_ || ink) gray <= 8'hFF;
    else if (v >= 11'd200 && v < 11'd360) gray <= {4{bar}};
    else if (v >= 11'd400 && v < 11'd656) gray <= {8{u < (quarter << 1) ? u[0] : v[0]}};
    else gray <= 8'h20;
    if (reset) {de, hsync, vsync} <= '0;
  end
endmodule
