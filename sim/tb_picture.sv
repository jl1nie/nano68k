// T2 (boards/console138k/picture) at its pins: the TMDS lanes are decoded back into a picture, which is compared pixel
// by pixel with one drawn here from the description in docs/system/console138k.md and the turn mapping of
// docs/video/portrait.md; sync timing against its numbers and against rtl/video/scanout.sv; the serial text.
`timescale 1ns/1fs
module tb_picture;
  localparam int SECOND = 2_500_000;               // 50 ms between reports: 3 frames
  localparam int DIVISOR = 16;
  logic clk = 0;
  always #10 clk = !clk;
  logic uart_rx = 1;
  wire uart_tx, hdmi_5v, tmds_clk_p, tmds_clk_n;
  wire [2:0] tmds_d_p, tmds_d_n;
  picture #(.SECOND(SECOND), .DIVISOR(DIVISOR), .BUILD(2701021530)) dut(.*);

  initial #1000 if (hdmi_5v !== 1'b1) $fatal(1, "K14 is not high");
  always @(hdmi_5v) if ($time > 0 && hdmi_5v !== 1'b1) $fatal(1, "K14 fell");

  // ---- the reference timing: scanout's mode 0, disabled. Its outputs are one clock behind the pattern's.
  wire ref_de, ref_hs, ref_vs;
  scanout reference(.pix_clk(dut.pix_clk), .pix_reset(dut.pix_reset), .mem_clk(dut.pix_clk), .mem_reset(dut.pix_reset),
    .enable(1'b0), .mode(1'b0), .depth2(1'b0), .turn(2'd0), .base(21'd0), .palette(32'd0), .underrun(), .base_taken(),
    .req(), .gnt(1'b0), .addr(), .len(), .step(), .rvalid(1'b0), .rdata(32'd0), .de(ref_de), .hsync(ref_hs),
    .vsync(ref_vs), .gray());
  logic de1, hs1, vs1; int matched = 0;
  always @(posedge dut.pix_clk) begin
    {de1, hs1, vs1} <= {dut.de, dut.hsync, dut.vsync};
    if (!dut.pix_reset && $realtime > 5000) begin
      matched++;
      if (matched > 4 && {de1, hs1, vs1} !== {ref_de, ref_hs, ref_vs})
        $fatal(1, "timing differs from scanout: %b%b%b, scanout %b%b%b", de1, hs1, vs1, ref_de, ref_hs, ref_vs);
    end
  end

  // ---- the expected pictures
  byte unsigned want [0:2][0:720*1280-1];
  function automatic bit glyph(input int cell_, input int turn, input int col, input int row);
    string g [7];
    case (cell_)
      0: g = '{"#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."};
      1: g = '{".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."};
      2: g = '{"####.", "#...#", "#...#", "####.", "#....", "#....", "#...."};
      4: case (turn)
           0: g = '{".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."};
           1: g = '{"..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."};
           default: g = '{".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"};
         endcase
      default: return 0;
    endcase
    return col < 5 && g[row].getc(col) == "#";
  endfunction
  initial for (int turn = 0; turn < 3; turn++) begin
    int w, h, x, y, p;
    w = turn == 0 ? 1280 : 720; h = turn == 0 ? 720 : 1280;
    for (int v = 0; v < h; v++) for (int u = 0; u < w; u++) begin
      p = 'h20;
      if (v >= 200 && v < 360) p = 'h55 * (u * 4 / w);
      if (v >= 400 && v < 656) p = (u < w / 2 ? u % 2 : v % 2) ? 'hFF : 0;
      if (u >= 48 && u < 48 + 5*128 && v >= 40 && v < 40 + 7*16)
        if (glyph((u - 48) / 128, turn, (u - 48) % 128 / 16, (v - 40) / 16)) p = 'hFF;
      if (u == 0 || v == 0 || u == w - 1 || v == h - 1) p = 'hFF;
      if (turn == 0) begin x = u; y = v; end
      else if (turn == 1) begin x = v; y = 719 - u; end
      else begin x = 1279 - v; y = u; end
      want[turn][y * 1280 + x] = 8'(p);
    end
  end

  // ---- the monitor
  function automatic int ctl_of(input logic [9:0] s);
    case (s)
      10'b1101010100: return 0;
      10'b0010101011: return 1;
      10'b0101010100: return 2;
      10'b1010101011: return 3;
      default: return -1;
    endcase
  endfunction
  function automatic logic [7:0] decode(input logic [9:0] s);
    logic [7:0] d;
    d = s[9] ? ~s[7:0] : s[7:0];
    decode[0] = d[0];
    for (int i = 1; i < 8; i++) decode[i] = s[8] ? d[i] ^ d[i-1] : ~(d[i] ^ d[i-1]);
  endfunction

  byte unsigned seen [0:720*1280-1];
  int x = 0, y = 0, frames = 0, sym = 0, last_hs = 0, last_de_end = 0, line_no = 0, vs_line = 0, bitpos = 0;
  bit aligned = 0, was_hs = 0, was_vs = 0, was_de = 0, whole = 0;
  int compare = -1, compared = 0;                  // the turn the next whole frame must show
  event frame_done;
  logic [9:0] sh [0:3];
  always @(posedge dut.ser_clk or negedge dut.ser_clk) begin
    #0.4;
    for (int i = 0; i < 3; i++) begin
      sh[i] = {tmds_d_p[i], sh[i][9:1]};
      if (tmds_d_n[i] !== !tmds_d_p[i]) $fatal(1, "lane %0d not differential", i);
    end
    sh[3] = {tmds_clk_p, sh[3][9:1]};
    if (tmds_clk_n !== !tmds_clk_p) $fatal(1, "clock lane not differential");
    if (!dut.pix_reset) begin
      if (sh[3] === 10'b0000011111) begin
        if (aligned && bitpos != 9) $fatal(1, "clock lane period");
        aligned = 1; bitpos = 0; symbol();
      end else begin
        bitpos++;
        if (aligned && bitpos > 9) $fatal(1, "clock lane stopped");
      end
    end
  end

  task automatic symbol;
    int c;
    bit de, hs, vs;
    sym++;
    c = ctl_of(sh[0]);
    de = c < 0; hs = de ? 0 : c[0]; vs = de ? was_vs : c[1];
    if (sym < 20) return;                            // the pipeline fills
    if (de) begin
      if (ctl_of(sh[1]) >= 0 || ctl_of(sh[2]) >= 0) $fatal(1, "lanes disagree about the data period");
      if (decode(sh[1]) !== decode(sh[0]) || decode(sh[2]) !== decode(sh[0]))
        $fatal(1, "pixel %0d,%0d is not gray: %h %h %h", x, y, decode(sh[2]), decode(sh[1]), decode(sh[0]));
      if (x >= 1280 || y >= 720) begin
        if (whole) $fatal(1, "picture larger than 1280x720");
      end else seen[y * 1280 + x] = decode(sh[0]);
      x++;
    end else if (ctl_of(sh[1]) !== 0 || ctl_of(sh[2]) !== 0) $fatal(1, "control bits on lane 1 or 2");
    if (was_de && !de) begin
      if (whole && x != 1280) $fatal(1, "line %0d has %0d pixels", y, x);
      x = 0; y++; last_de_end = sym;
    end
    if (hs && !was_hs) begin
      if (whole && sym - last_hs != 1650) $fatal(1, "line of %0d clocks", sym - last_hs);
      if (whole && last_de_end > last_hs && sym - last_de_end != 110) $fatal(1, "front porch %0d", sym - last_de_end);
      last_hs = sym; line_no++;
    end
    if (!hs && was_hs && whole && sym - last_hs != 40) $fatal(1, "hsync of %0d clocks", sym - last_hs);
    if (vs != was_vs) begin
      if (whole && sym != last_hs) $fatal(1, "vsync moves %0d clocks after hsync", sym - last_hs);
      if (vs) begin
        if (whole) begin
          if (line_no - vs_line != 750) $fatal(1, "frame of %0d lines", line_no - vs_line);
          if (y != 720) $fatal(1, "%0d lines of picture", y);
        end
        vs_line = line_no;
        if (whole && compare >= 0) begin
          for (int i = 0; i < 720*1280; i++)
            if (seen[i] !== want[compare][i])
              $fatal(1, "turn %0d: pixel %0d,%0d is %h, want %h", compare, i % 1280, i / 1280, seen[i], want[compare][i]);
          compared++; $display("  frame equal, turn %0d", compare); compare = -1;
        end
        whole = 1; y = 0; frames++;
        -> frame_done;
      end else if (whole && line_no - vs_line != 5 && frames > 1) $fatal(1, "vsync of %0d lines", line_no - vs_line);
    end
    was_de = de; was_hs = hs; was_vs = vs;
  endtask

  // ---- serial line
  localparam real BIT = 20.0 * DIVISOR;
  int reports = 0, frames_said = 0, turn_said = -1;
  initial begin
    string s = "";
    forever begin
      byte unsigned b;
      @(negedge uart_tx);
      #(BIT / 2);
      for (int i = 0; i < 8; i++) begin #(BIT); b[i] = uart_tx; end
      #(BIT); if (uart_tx !== 1) $fatal(1, "stop bit");
      if (b == 8'h0A) begin
        int build, lock, n, turn;
        if ($sscanf(s, "T2 picture, build %d lock=%d frames=%d turn=%d", build, lock, n, turn) != 4 ||
            build != 32'd2701021530) $fatal(1, "report '%s'", s);
        if (lock != 1) $fatal(1, "lock=%0d", lock);
        if (reports > 0 && (n - frames_said < 2 || n - frames_said > 4))
          $fatal(1, "%0d frames in 50 ms", n - frames_said);
        frames_said = n; turn_said = turn; reports++; s = "";
      end else if (b != 8'h0D) s = {s, string'(b)};
    end
  end
  task automatic send(input byte unsigned b);
    uart_rx = 0; #(BIT);
    for (int i = 0; i < 8; i++) begin uart_rx = b[i]; #(BIT); end
    uart_rx = 1; #(BIT);
  endtask

  task automatic turned(input byte unsigned b, input int turn);
    if (b != 8'hAA) begin
      send(b);
      @(frame_done); @(frame_done);               // taken over at the next vertical blank
    end
    compare = turn;
    @(frame_done);
    if (compare != -1) $fatal(1, "no frame compared");
  endtask

  initial begin
    @(frame_done);
    turned(8'hAA, 0);
    turned("1", 1);
    turned(8'h02, 2);
    turned(8'h00, 0);
    turned("2", 2);
    turned(8'h01, 1);
    turned("0", 0);
    while (reports < 3) #1_000_000;
    if (turn_said != 0) $fatal(1, "turn=%0d in the report", turn_said);
    $display("PASS T2: %0d frames compared pixel by pixel in three directions, timing as scanout, %0d reports, K14 high",
      compared, reports);
    $finish;
  end
  initial #600_000_000 $fatal(1, "timeout: %0d frames, %0d compared", frames, compared);
endmodule
