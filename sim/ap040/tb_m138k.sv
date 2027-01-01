// The whole 138K system with a card model and a memory: does the boot ROM start the card's image, or say why not?
// +card=HEX (from sector 8) +says=TEXT (_ for blank) +code=HEX: what must be printed, and the progress code then
// +times=N: how often. +picture: the image is display_image.S; each picture it announces is compared pixel by pixel. +input: the image is input_image.S; INPUT frames and a report are sent when it is ready. Faults: +poke=BYTE +crc=BLOCK +crctimes=N +dead +notready +old +stuck=BIT +dq=BIT +noirq +nmi; +again: insert card, then Ctrl-R; +keys=HEX +rom=HEX
`timescale 1ns/1ps
module tb_m138k;
  parameter int RAM = 32'h0010_0000;                // its upper half is the framebuffer
  logic clk = 0, rst_n = 0; always #20 clk = !clk;
  longint cyc = 0; always @(posedge clk) cyc <= cyc + 1;
  logic [15:0] keys = 16'h8000; logic [7:0] progress; logic stopped, panicked, uart_rx = 1, uart_tx;
  logic sd_clk, sd_cmd_o, sd_cmd_oe, c_cmd_o, c_cmd_oe; logic [3:0] sd_dat_o, sd_dat_oe, c_dat_o, c_dat_oe;
  wire cmd = sd_cmd_oe ? sd_cmd_o : c_cmd_oe ? c_cmd_o : 1'b1; wire [3:0] dat = (sd_dat_o & sd_dat_oe) | (c_dat_o & c_dat_oe) | ~(sd_dat_oe | c_dat_oe);
  logic m_reset, m_valid, m_write, m_ready = 0, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  logic pix_clk = 0, pix_reset = 1, de, hsync, vsync; logic [7:0] gray;
  initial if ($test$plusargs("picture")) begin fork forever #6.734 pix_clk = !pix_clk; join_none repeat (8) @(posedge pix_clk); pix_reset = 0; end
  // +input: keyboard and mouse reports on a 48 MHz clock of their own
  logic usb_clk = 0; logic [1:0] kbd_report = 0, mouse_report = 0; logic [1:0][7:0] kbd_modifiers = 0, mouse_btn = 0, mouse_wheel = 0;
  logic [1:0][47:0] kbd_keys = 0; logic [1:0][11:0] mouse_dx = 0, mouse_dy = 0; bit input_ready = 0;
  initial if ($test$plusargs("input")) begin #3.1; forever #10.4167 usb_clk = !usb_clk; end
  m138k_system #(.RAM_BYTES(RAM)) dut(.pix_clk, .pix_reset, .de, .hsync, .vsync, .gray, .clk, .rst_n, .keys, .progress, .stopped, .panicked, .uart_rx, .uart_tx, .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i(cmd), .sd_dat_o, .sd_dat_oe, .sd_dat_i(dat),
    .usb_clk, .kbd_report, .kbd_modifiers, .kbd_keys, .mouse_report, .mouse_btn, .mouse_dx, .mouse_dy, .mouse_wheel,
    .m_reset, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata, .m_be, .m_rdata);
  sd_native #(.SIZE(262144)) card(.sclk(sd_clk), .cmd, .dat, .cmd_o(c_cmd_o), .cmd_oe(c_cmd_oe), .dat_o(c_dat_o), .dat_oe(c_dat_oe));

  // memory: a request a clock, up to 8 reads outstanding, each answered 16 clocks after it was taken, in order;
  // with an address line stuck at 0 or a data line stuck at 1
  logic [255:0] mem [RAM / 32]; int stuck = -1, dq = -1; logic [26:5] x;
  logic [255:0] flying[$], data; longint due[$];
  always @(posedge clk) begin
    m_rvalid <= 0; m_ready <= !m_reset;
    if (m_reset) begin flying.delete(); due.delete(); end
    else begin
      if (m_valid && m_ready) begin
        x = m_addr; if (stuck >= 5) x[stuck] = 0; if (x >= RAM / 32) $fatal(1, "memory address %h", {x, 5'd0});
        if (m_write) begin for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[x][255 - 8*i -: 8] = m_wdata[255 - 8*i -: 8]; end
        else begin
          data = mem[x]; if (dq >= 0) for (int i = 0; i < 8; i++) data[32*i + dq] = 1;
          flying.push_back(data); due.push_back(cyc + 15); if (due.size() > 8) $fatal(1, "more than 8 reads");
        end
      end
      if (due.size() != 0 && due[0] <= cyc) begin m_rvalid <= 1; m_rdata <= flying.pop_front(); void'(due.pop_front()); end
    end
  end

  // ---- +picture: what the program says it shows. Long word i of the framebuffer holds i times 9E3779B1.
  int pictures = 0, asked = 0;
  // picture 5: the image's BitBLT commands, done pixel by pixel on a copy of the framebuffer
  logic [31:0] fbm[131072];
  function automatic logic [1:0] pixel_at(int p); return fbm[p >> 4][31 - 2*(p % 16) -: 2]; endfunction
  function automatic void set_pixel(int p, logic [1:0] v); fbm[p >> 4][31 - 2*(p % 16) -: 2] = v; endfunction
  function automatic void copy(int sx, int sy, int dx, int dy, int w, int h);
    logic [1:0] held[$];
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) held.push_back(pixel_at((sy + y) * 1280 + sx + x));
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) set_pixel((dy + y) * 1280 + dx + x, held.pop_front());
  endfunction
  function automatic void glyph(int dx, int dy, int fg, bit see_through);
    for (int y = 0; y < 13; y++) for (int x = 0; x < 13; x++) begin
      logic [31:0] row; row = 32'(y) * 32'h9E3779B1;
      if (row[31 - x]) set_pixel((dy + y) * 1280 + dx + x, 2'(fg)); else if (!see_through) set_pixel((dy + y) * 1280 + dx + x, 0);
    end
  endfunction
  function automatic void draw;
    for (int i = 0; i < 'h10000; i++) fbm[i] = 32'(i) * 32'h9E3779B1;
    fbm[0] = 32'(RAM - 'h80000);              // the ROM's test of the address lines, at the restart, leaves a word its address
    for (int y = 0; y < 40; y++) for (int x = 0; x < 300; x++) set_pixel((10 + y) * 1280 + 21 + x, 2);
    copy(3, 100, 4, 103, 600, 60);
    copy(0, 413, 0, 400, 1280, 100);
    glyph(101, 300, 1, 1); glyph(201, 300, 3, 0);
    for (int y = 0; y < 9; y++) for (int x = 0; x < 77; x++) set_pixel((600 + y) * 1280 + 250 + x, pixel_at((600 + y) * 1280 + 250 + x) ^ 2'd3);
  endfunction
  task automatic picture(int number);
    bit two; logic [31:0] pal; int start, k, wpl; logic was;
    case (number)
      1: begin two = 1; start = 'h1280; pal = 32'hf0a05010; end
      2: begin two = 1; start = 'h2a00; pal = 32'hf0a05010; end
      3: begin two = 0; start = 'h0380; pal = 32'hc8905818; end
      5: begin two = 1; start = 0; pal = 32'hf0a05010; draw(); end
      default: begin two = 1; start = 'h1280; pal = 32'hf0a05010; end
    endcase
    wpl = two ? 80 : 40;
    was = 1; forever begin @(negedge pix_clk); if (vsync && !was) break; was = vsync; end
    k = 0;
    while (k < 1280 * 720) begin
      @(negedge pix_clk);
      if (de) begin
        int px, n; logic [31:0] w; logic [1:0] v;
        px = k % 1280; n = two ? px / 16 : px / 32;
        w = number == 5 ? fbm[start / 4 + (k / 1280) * wpl + n] : 32'(start / 4 + (k / 1280) * wpl + n) * 32'h9E3779B1;
        v = two ? w[31 - 2*(px % 16) -: 2] : {2{w[31 - px % 32]}};
        if (gray !== pal[8*v +: 8]) $fatal(1, "picture %0d: pixel %0d,%0d is %h, want %h", number, px, k / 1280, gray, pal[8*v +: 8]);
        k++;
      end
    end
    pictures++; $display("picture %0d: %0d pixels compared", number, k);
  endtask
  initial begin int taken; taken = 0; forever begin wait (asked != taken); taken = asked; picture(taken); end end

  // terminal. After the bench's HELLO (+input) the line is framed: the answer is taken out and checked.
  bit framed = 0; int dle = 0, answers = 0; logic [7:0] answer[$];
  function automatic logic [15:0] crc(logic [7:0] s[$]);   // CRC-16 CCITT; zero over a frame with its CRC
    logic [15:0] c; c = 16'hFFFF;
    foreach (s[i]) begin c ^= {s[i], 8'd0}; repeat (8) c = c[15] ? {c[14:0], 1'b0} ^ 16'h1021 : {c[14:0], 1'b0}; end
    return c;
  endfunction
  string text = "", says = "image ok", s; int code = 'h0C, times = 1, seen = 0; logic [7:0] b;
  initial forever begin
    @(negedge uart_tx); repeat (217 + 108) @(posedge clk); for (int i = 0; i < 8; i++) begin b[i] = uart_tx; repeat (217) @(posedge clk); end
    if (!uart_tx) $fatal(1, "no stop bit");
    if (framed && dle == 0 && b == 8'h10) begin dle = 1; continue; end
    if (dle == 1 && b != 8'h10) begin dle = 2; answer = {b}; continue; end
    if (dle == 2) begin
      answer.push_back(b);
      if (answer.size() > 2 && answer.size() == int'(answer[1]) + 4) begin
        if (answer[0] != 8'h20 || answer[1] != 6 || answer[2] != 1 || answer[3] != 8 || crc(answer) != 0) $fatal(1, "HELLO answer");
        answers++; dle = 0;
      end
      continue;
    end
    dle = 0;
    if (b == 8'h0A) $display("%0.1f ms: %s", real'(cyc) / 25000, text); if (b == 8'h0A && $test$plusargs("picture") && text.len() == 2 && text[0] == "p") asked = int'(text[1]) - "0";
    if (b == 8'h0A && text == "input ready") input_ready = 1;
    if (b == 8'h0A) text = ""; else if (b != 8'h0D) text = {text, string'(b)};
    if (text == says && b != 8'h0D) seen++;
  end
  task automatic key(logic [7:0] c); uart_rx = 0; repeat (217) @(posedge clk); for (int i = 0; i < 8; i++) begin uart_rx = c[i]; repeat (217) @(posedge clk); end uart_rx = 1; repeat (434) @(posedge clk); endtask

  // ---- +input: a key and a movement as the PC sends them, then a report on socket 1's ports
  task automatic send_frame(logic [7:0] code, logic [7:0] data[$]);
    logic [7:0] f[$]; logic [15:0] c;
    f = {code, 8'(data.size())}; foreach (data[i]) f.push_back(data[i]);
    c = crc(f); f.push_back(c[15:8]); f.push_back(c[7:0]);
    key(8'h10); foreach (f[i]) key(f[i]);
  endtask
  task automatic send_input(logic [55:0] k, logic [7:0] btn, logic [15:0] x, logic [15:0] y, logic [7:0] w);
    send_frame(8'h21, '{k[55:48], k[47:40], k[39:32], k[31:24], k[23:16], k[15:8], k[7:0], btn, x[15:8], x[7:0], y[15:8], y[7:0], w});
  endtask
  initial begin
    wait (input_ready);
    framed = 1; send_frame(8'h20, '{8'd1, 8'd0});
    send_input(56'h0, 0, 16'd100, 16'd200, 8'd10);     // sets the counters
    send_input(56'h02_04_05_06_07_08_09, 0, 16'd100, 16'd200, 8'd10);
    send_input(56'h02_04_05_06_07_08_09, 8'd1, 16'd97, 16'd205, 8'd9);
    repeat (1000) @(posedge clk); @(negedge usb_clk);
    kbd_modifiers[1] = 8'h20; kbd_keys[1] = 48'h1B1C1D000000; kbd_report[1] = 1; @(negedge usb_clk); kbd_report[1] = 0; kbd_keys[1] = 0;
  end

  int poke = -1, fd, slowest = 0; string file; logic [7:0] img [262144 - 4096]; longint limit = 6_000_000;
  task automatic await(string w, int n); while (seen < n) begin @(posedge clk); if (cyc > limit) $fatal(1, "never says \"%s\" %0d times; progress %h, now \"%s\"", w, n, progress, text); end if (progress != 8'(code)) $fatal(1, "progress code %h, want %h", progress, code); endtask
  initial begin
    for (int i = 0; i < RAM / 32; i++) for (int j = 0; j < 8; j++) mem[i][32*j +: 32] = $urandom;
    for (int i = 0; i < 262144; i++) card.mem[i] = 8'($urandom);
    if ($value$plusargs("card=%s", file)) begin $readmemh(file, img); for (int i = 0; i < 262144 - 4096; i++) card.mem[4096 + i] = img[i]; end
    if ($value$plusargs("poke=%d", poke)) card.mem[poke] ^= 8'h10;
    if ($value$plusargs("crc=%d", card.at)) begin card.f_dcrc = 1; card.f_bit = 77; void'($value$plusargs("crctimes=%d", card.f_times)); end
    card.f_dead = $test$plusargs("dead") != 0; card.f_notready = $test$plusargs("notready") != 0; card.old = $test$plusargs("old") != 0;
    void'($value$plusargs("limit=%d", limit)); void'($value$plusargs("stuck=%d", stuck)); void'($value$plusargs("dq=%d", dq)); void'($value$plusargs("code=%h", code)); void'($value$plusargs("times=%d", times)); void'($value$plusargs("keys=%h", keys));
    if ($value$plusargs("says=%s", s)) begin says = s; for (int i = 0; i < s.len(); i++) if (s[i] == "_") says[i] = " "; end
    if ($value$plusargs("rom=%s", file)) $readmemh(file, dut.rom.rom);
    repeat (10) @(posedge clk); rst_n = 1;
    if ($test$plusargs("noirq")) force dut.ipl_n = 3'd7;
    if ($test$plusargs("nmi")) begin while (progress != 9) @(posedge clk); repeat (3000) @(posedge clk); force dut.ipl_n = 3'd0; end
    await(says, times);
    if ($test$plusargs("again")) begin
      card.f_dead = 0; key("x"); repeat (20000) @(posedge clk); if (progress != 8'(code)) $fatal(1, "any key restarts"); says = "image ok"; code = 'h0C; seen = 0; key(8'h12); limit = cyc + 6_000_000; await(says, 1);
    end
    if ($test$plusargs("picture") && pictures != 5) $fatal(1, "%0d of 5 pictures compared", pictures);
    if ($test$plusargs("input") && answers != 1) $fatal(1, "%0d answers to HELLO", answers);
    $display("PASS after %0d clocks, %0d card commands", cyc, card.commands); $finish;
  end
endmodule
