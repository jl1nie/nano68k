// The portrait picture of scanout on a memory with random delays, every pixel against the mapping of
// docs/video/portrait.md, acceptance 1. +turn=1|2 +depth2=0|1 +test=frames|pan|late|disable|turns +seed=N
`timescale 1ns/1ps
module tb_portrait;
  parameter int BW = 32, COLS = 16, GROUPS = 12;
  localparam int HT = 1650, VT = 750, HS0 = 1390, HS1 = 1430, VS0 = 725, VS1 = 730;
  logic pix_clk = 0, mem_clk = 0;
  always #6.734 pix_clk = ~pix_clk;
  always #18.518 mem_clk = ~mem_clk;
  logic pix_reset = 1, mem_reset = 1, enable = 0, depth2;
  wire mode = 1'b0;
  logic [1:0] turn;
  logic [20:0] base = 21'h12345;
  wire [31:0] palette = 32'hf0a05010;                // no entry is black, so a black strip shows
  wire req, underrun, base_taken; logic gnt = 0, rvalid = 0;
  wire [20:0] addr; wire [3:0] len; wire [5:0] step; logic [BW-1:0] rdata = 0;
  wire de, hsync, vsync; wire [7:0] gray;
  scanout #(.BW(BW), .COLS(COLS), .GROUPS(GROUPS)) dut(.*);

  function automatic logic [31:0] word_at(input logic [20:0] a);
    word_at = {a[10:0], a} * 32'h9e3779b1 ^ {11'h2a5, a};
  endfunction
  function automatic logic [BW-1:0] wide_at(input logic [20:0] a);
    for (int i = 0; i < BW/32; i++) wide_at[BW-1 - 32*i -: 32] = word_at(21'(a + i));
  endfunction

  // ---- the picture as the monitor is read
  int x = -1, y = -1; bit locked = 0, was_vs = 0;
  int seed = 1;

  // ---- memory: random grant delay and gaps between the words; each request takes words step apart
  bit no_grant = 0, no_data = 0, calm = 1;
  int groups = 0, line_groups = 0, most_groups = 0; realtime asked = 0;
  initial forever begin
    @(negedge mem_clk);
    if (req) begin
      logic [20:0] a; logic [5:0] s; int n; bit turned;
      a = addr; s = step; n = len; turned = s != 1;
      if (turned) begin
        if (n != 8 || (s != 24 && s != 48)) $fatal(1, "request of %0d words, %0d apart", n, s);
        // the fetch is spread out: groups of eight lines, evenly spaced
        if (calm && asked != 0 && $realtime - asked < 0.8 * 13.468 * (HT / GROUPS))
          $fatal(1, "groups %0.0f ns apart", $realtime - asked);
        asked = $realtime; line_groups++; groups++;
      end else if (n < 1 || n > 8) $fatal(1, "length %0d", n);
      repeat ($urandom_range(5)) begin
        @(negedge mem_clk);
        if (!req || addr !== a || len !== 4'(n) || step !== s) $fatal(1, "request not held");
      end
      while (no_grant) begin
        @(negedge mem_clk);
        if (!req || addr !== a || len !== 4'(n) || step !== s) $fatal(1, "request not held");
      end
      gnt = 1; @(negedge mem_clk); gnt = 0;
      for (int i = 0; i < n; i++) begin
        repeat ($urandom_range(2)) @(negedge mem_clk);
        while (no_data) @(negedge mem_clk);
        if (req) $fatal(1, "overlapping request");
        rvalid = 1; rdata = turned ? wide_at(21'(a + i * s)) : BW'(word_at(21'(a + i)));
        @(negedge mem_clk); rvalid = 0;
      end
    end
  end

  // ---- the expected pixel, directly from the contract
  logic [20:0] taken_base = 0, shown = 0; int takes = 0;
  always @(posedge mem_clk) if (base_taken && enable) begin taken_base = base; takes++; end
  function automatic logic [1:0] want(input int sx, input int sy);
    int u, v; logic [31:0] w;
    if (turn == 1) begin v = sx; u = 719 - sy; end
    else if (turn == 2) begin v = 1279 - sx; u = sy; end
    else begin u = sx; v = sy; end                       // landscape
    if (turn == 1 || turn == 2) w = word_at(21'(shown + v * (depth2 ? 48 : 24) + (depth2 ? u/16 : u/32)));
    else w = word_at(21'(shown + v * (depth2 ? 80 : 40) + (depth2 ? u/16 : u/32)));
    want = depth2 ? w[31 - 2*(u % 16) -: 2] : {2{w[31 - u % 32]}};
  endfunction

  // compare: every pixel exact. tolerate: a strip may be black, but then all of it.
  // starting: a frame may be black, but then all of it.
  bit compare = 0, tolerate = 0, starting = 0, is_black = 0, frame_black = 0;
  int checked = 0, black_strips = 0, black_frames = 0, frames = 0, off = 0, strip = -1;
  always @(posedge pix_clk) off = enable ? 0 : off + 1;
  always @(negedge pix_clk) if (!pix_reset) begin
    if (locked) begin
      if (x == HT-1) begin
        x = 0; y = y == VT-1 ? 0 : y + 1;
        if (calm && line_groups > most_groups) most_groups = line_groups;
        if (calm && line_groups > GROUPS) $fatal(1, "%0d groups in scanline %0d", line_groups, y);
        line_groups = 0;
        if (y == 0) begin shown = taken_base; frames++; end
      end else x++;
      if (de !== (x < 1280 && y < 720)) $fatal(1, "de at %0d,%0d", x, y);
      if (hsync !== (x >= HS0 && x < HS1)) $fatal(1, "hsync at %0d,%0d", x, y);
      if (vsync !== ((y > VS0 || (y == VS0 && x >= HS0)) && (y < VS1 || (y == VS1 && x < HS0)))) $fatal(1, "vsync at %0d,%0d", x, y);
      if (!de) begin
        if (gray !== 8'd0) $fatal(1, "border at %0d,%0d", x, y);
      end else if (!enable) begin
        if (off > 16 && gray !== 8'd0) $fatal(1, "disabled output at %0d,%0d", x, y);
      end else if (compare) begin
        logic [1:0] v; int s;
        v = want(x, y); s = (turn == 1 ? 719 - y : y) / COLS;
        if (x == 0 && y == 0) begin frame_black = starting && gray === 8'd0; black_frames += frame_black; end
        if (x == 0 && (y == 0 || s != strip)) begin
          strip = s; is_black = tolerate && gray === 8'd0; black_strips += is_black;
        end
        if (gray !== (is_black || frame_black ? 8'd0 : palette[8*v +: 8]))
          $fatal(1, "pixel %0d,%0d is %h, want entry %0d (turn %0d, %0d bit)", x, y, gray, v, turn, depth2 ? 2 : 1);
        checked++;
      end
    end else if (vsync && !was_vs) begin locked = 1; x = HS0; y = VS0; end
    was_vs = vsync;
  end

  // ---- tests; waits sample on the rising edge, x and y change on the falling one
  task automatic to_line(int line); while (y == line) @(posedge pix_clk); while (y != line) @(posedge pix_clk); endtask
  task automatic mem_clocks(int n); repeat (n) @(negedge mem_clk); endtask
  task automatic frame;                              // from one vertical blank to the next, every pixel
    int from; from = checked; to_line(722);
    if (checked - from != 1280 * 720) $fatal(1, "%0d pixels", checked - from);
  endtask
  // After enable rose in line `at`: the rest of that picture is black, then each frame is whole: black or right.
  // It must be right from the next frame on, or from the one after if there was no time left before that.
  task automatic after_on(int at);
    compare = 0;
    if (at < 720) while (y < 720) begin @(posedge pix_clk); if (de && gray !== 8'd0) $fatal(1, "part of a frame after enable"); end
    compare = 1;
    if (at >= 650) begin starting = 1; while (y != 0) @(posedge pix_clk); while (y != 722) @(posedge pix_clk); starting = 0; end
    while (y != 722) @(posedge pix_clk);
  endtask
  task automatic on_at(int line);
    compare = 0; to_line(line);
    @(negedge mem_clk) enable = 1;
    after_on(line);
  endtask
  task automatic off_in_blank;
    to_line(722); compare = 0; @(negedge mem_clk) enable = 0; mem_clocks(100);
    if (req || underrun) $fatal(1, "not idle after disable");
  endtask

  string test;
  initial begin
    if (!$value$plusargs("turn=%d", turn)) turn = 1;
    if (!$value$plusargs("depth2=%d", depth2)) depth2 = 1;
    if (!$value$plusargs("test=%s", test)) test = "frames";
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    void'($urandom(seed));
    repeat (20) @(posedge mem_clk);
    @(negedge pix_clk) pix_reset = 0; @(negedge mem_clk) mem_reset = 0;
    wait (locked); repeat (3000) @(posedge pix_clk);
    if (groups != 0 || req) $fatal(1, "fetch while disabled");
    case (test)
      "frames": begin
        on_at(600); frame();
        groups = 0; frame(); frame();
        // 1280 lines in groups of eight, for every strip
        if (groups != 2 * ((720 + COLS - 1) / COLS) * 160) $fatal(1, "%0d groups in two frames", groups);
        if (underrun) $fatal(1, "false underrun");
        $display("PASS portrait frames BW=%0d turn=%0d depth2=%0d: at most %0d groups a scanline", BW, turn, depth2, most_groups);
      end
      // The start moves at any time, also right after it was taken: each frame is entirely old or new.
      "pan": begin
        on_at(722); frame();
        fork
          repeat (4) frame();
          begin
            for (int k = 0; k < 40; k++) begin repeat ($urandom_range(200000)) @(posedge pix_clk); @(negedge mem_clk) base = 21'($urandom); end
          end
          repeat (4) begin                           // in the clock after it is taken
            @(posedge mem_clk); while (!base_taken) @(posedge mem_clk);
            #1 base = 21'($urandom);
          end
        join
        if (underrun) $fatal(1, "underrun while panning");
        $display("PASS portrait panning BW=%0d turn=%0d depth2=%0d: %0d starts taken", BW, turn, depth2, takes);
      end
      // Late memory: whole strips black, sticky flag, and the frame after the next is right again.
      "late": begin
        int stops, from;
        on_at(722); frame();
        stops = 0;
        for (int k = 0; k < 7; k++) begin
          int at, lines;
          case (k)                                  // in the picture, long, over the frame's end, in the blank, at random
            0: begin at = 200; lines = 30 + COLS; end
            1: begin at = 100; lines = 400; end
            2: begin at = 690; lines = 90; end
            3: begin at = 722; lines = 27; end
            default: begin at = $urandom_range(749); lines = 1 + $urandom_range(3 * COLS); end
          endcase
          to_line(at); calm = 0; tolerate = 1; from = black_strips;
          if (k[0]) no_data = 1; else no_grant = 1;
          repeat (lines) begin repeat (HT) @(posedge pix_clk); end
          no_data = 0; no_grant = 0;
          if (k < 2 && !underrun) $fatal(1, "missed underrun");
          // to the end of this frame and through the next
          from = frames;
          while (frames < from + 1) @(posedge pix_clk);   // the next frame may still be short
          to_line(722);
          tolerate = 0; calm = 1; asked = 0;
          frame();
          stops++;
        end
        if (black_strips < 5) $fatal(1, "%0d black strips", black_strips);
        if (!underrun) $fatal(1, "underrun not sticky");
        off_in_blank(); on_at(722); frame();
        if (underrun) $fatal(1, "underrun not cleared");
        $display("PASS portrait late memory BW=%0d turn=%0d depth2=%0d: %0d stops, %0d black strips", BW, turn, depth2, stops, black_strips);
      end
      "disable": begin
        on_at(722); frame();
        for (int k = 0; k < 6; k++) begin
          // off with a request waiting or its words on their way; some of these on again before it has ended
          to_line($urandom_range(700));
          if ($test$plusargs("trace")) $display("k=%0d at line %0d, frame %0d", k, y, frames);
          calm = 0; compare = 0;
          if (k[0]) no_grant = 1; else if (k >= 2) no_data = 1;
          wait (req); mem_clocks(k[0] ? 5 : $urandom_range(3));
          @(negedge mem_clk) enable = 0;
          mem_clocks(20);
          if (k >= 4) begin enable = 1; mem_clocks(40); end
          no_grant = 0; no_data = 0;
          if (k < 4) begin
            mem_clocks(200); if (req) $fatal(1, "request after disable");
            groups = 0; repeat (2 * HT) @(posedge pix_clk);
            if (groups != 0 || underrun) $fatal(1, "fetch or underrun after disable");
            if (k >= 2) begin to_line($urandom_range(749)); on_at(y); end
            else on_at(722);
          end else after_on(y);
          calm = 1; asked = 0;
          frame();
        end
        $display("PASS portrait disable BW=%0d turn=%0d depth2=%0d", BW, turn, depth2);
      end
      // Direction and depth change between frames, through landscape too.
      "turns": begin
        logic [1:0] order[8]; bit deep[8];
        order = '{1, 2, 0, 1, 3, 2, 1, 2};
        deep = '{1, 1, 1, 0, 0, 0, 1, 0};
        on_at(722); frame();
        for (int k = 0; k < 8; k++) begin
          off_in_blank();
          turn = order[k]; depth2 = deep[k]; base = 21'($urandom);
          mem_clocks(10); asked = 0;
          on_at(722); frame();
          if (underrun) $fatal(1, "underrun after a change");
        end
        $display("PASS portrait direction changes BW=%0d", BW);
      end
      default: $fatal(1, "unknown test");
    endcase
    $finish;
  end
  initial begin #2s; $fatal(1, "timeout"); end
endmodule
