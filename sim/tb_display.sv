// display.sv on a memory: registers, refused accesses, interrupt, scanout's rules under writes at random times, and whole
// frames. Contract: docs/video/display138.md, acceptance 3. +seed=N +half=NS (half a CPU clock: 20 is 25 MHz, 14.7 is 34 MHz)
`timescale 1ns/1ps
module tb_display;
  localparam logic [21:0] FB = 22'h3FC000;           // framebuffer, in 32-byte lines
  localparam int ID = 0, CONTROL = 4, START = 8, PALETTE = 12, STATUS = 16, INTEN = 20, FRAMES = 24, SIZE = 28;
  localparam int DST = 64, DBASE = 68, BLIT_SIZE = 84, COMMAND = 92;
  real half = 20.0;
  logic pix_clk = 0, clk = 0;
  always #6.734 pix_clk = ~pix_clk;
  initial begin void'($value$plusargs("half=%f", half)); forever #(half) clk = ~clk; end
  logic pix_reset = 1, rst_n = 0, dev_reset = 0, sel = 0, we = 0; logic [11:0] addr = 0; logic [3:0] be = 0; logic [31:0] wdata = 0;
  wire ack, err, irq, de, hsync, vsync; wire [31:0] rdata; wire [7:0] gray;
  wire m_valid; wire [26:5] m_addr; logic m_ready = 0, m_rvalid = 0; logic [255:0] m_rdata = 0;
  // BitBLT's port stays shut here; tb_blit works it
  logic l2_idle = 1, b_ready = 0, b_rvalid = 0; wire b_valid, b_write; wire [26:5] b_addr; wire [255:0] b_wdata; wire [31:0] b_be;
  display dut(.*);

  function automatic logic [31:0] word_of(input logic [24:0] a);
    word_of = (32'(a) * 32'h9e3779b1) ^ (32'(a) >> 7) ^ 32'h5a5a0f0f;
  endfunction
  function automatic logic [255:0] line_of(input logic [21:0] a);
    for (int i = 0; i < 8; i++) line_of[255 - 32*i -: 32] = word_of({a, 3'(i)});
  endfunction

  // ---- memory: random ready, answers in order 1 to 40 clocks later
  int cycle = 0; bit stopped = 0, m_held = 0; logic [21:0] held_addr, flying[$]; int due[$];
  always @(negedge clk) begin
    m_ready = !stopped && $urandom_range(3) != 0;
    m_rvalid = 0;
    if (!stopped && due.size() != 0 && due[0] <= cycle) begin
      logic [21:0] a; a = flying.pop_front(); void'(due.pop_front()); m_rvalid = 1; m_rdata = line_of(a);
    end
  end
  always @(posedge clk) if (rst_n) begin
    cycle++;
    if (m_held && (!m_valid || m_addr !== held_addr)) $fatal(1, "memory request abandoned");
    m_held = m_valid && !m_ready; held_addr = m_addr;
    if (m_valid && m_ready) begin
      if (m_addr < FB) $fatal(1, "read outside the framebuffer at %h", m_addr);
      flying.push_back(m_addr); due.push_back(cycle + 1 + $urandom_range(39));
    end
  end

  // ---- scanout's rules: depth and palette change only while off, four clocks of each domain from both edges of enable
  realtime t_fall = 0, t_change = 0; logic was_on = 0, was_two = 0; logic [31:0] was_pal = 0; logic [1:0] was_turn = 0; int falls = 0, changes = 0;
  always @(negedge clk) if (rst_n) begin
    realtime least; least = 4 * (half > 6.734 ? 2 * half : 13.468);
    if (was_on && !dut.scan.enable) begin t_fall = $realtime; falls++; end
    if (dut.scan.depth2 !== was_two || dut.scan.palette !== was_pal || dut.scan.turn !== was_turn) begin
      if (dut.scan.enable || was_on) $fatal(1, "depth, direction or palette changed while on");
      if (t_fall != 0 && $realtime - t_fall < least) $fatal(1, "changed %0t after switching off", $realtime - t_fall);
      t_change = $realtime; changes++;
    end
    if (!was_on && dut.scan.enable) begin
      if (t_fall != 0 && $realtime - t_fall < least) $fatal(1, "on again after %0t", $realtime - t_fall);
      if (t_change != 0 && $realtime - t_change < least) $fatal(1, "on %0t after a change", $realtime - t_change);
    end
    was_on = dut.scan.enable; was_two = dut.scan.depth2; was_pal = dut.scan.palette; was_turn = dut.scan.turn;
  end

  // ---- the device port; every access ends in the next clock
  logic [31:0] got; bit refused, irq_at_end;
  task automatic access(bit write, int offset, logic [31:0] d = 0, logic [3:0] lanes = 4'hF);
    @(negedge clk); sel = 1; we = write; addr = 12'(offset); be = lanes; wdata = d;
    @(negedge clk);
    if (ack === err) $fatal(1, "access to %h: ack %b err %b", offset, ack, err);
    got = rdata; refused = err; irq_at_end = irq; sel = 0; we = 0;
  endtask
  task automatic write(int offset, logic [31:0] d); access(1, offset, d); if (refused) $fatal(1, "write %h refused", offset); endtask
  task automatic read(int offset, logic [31:0] want);
    access(0, offset); if (refused || got !== want) $fatal(1, "register %h is %h, want %h", offset, got, want);
  endtask
  task automatic read_any(int offset); access(0, offset); if (refused) $fatal(1, "read %h refused", offset); endtask
  task automatic clocks(int n); repeat (n) @(negedge clk); endtask

  // ---- frames
  logic [31:0] want_start = 0, want_pal = 0; bit want_two = 0; int want_turn = 0; logic [18:0] shown = 0; int takes = 0, frames_seen = 0;
  always @(posedge clk) if (dut.taken && dut.enable) begin shown = 19'(want_start); takes++; end
  task automatic taken; int t; t = takes; while (takes == t) @(posedge clk); @(negedge clk); endtask
  task automatic whole_frame;                       // the frame whose start was just taken
    int k; logic was; taken();
    was = 1; forever begin @(negedge pix_clk); if (vsync && !was) break; was = vsync; end   // after the last line: the old frame is out
    taken();
    if (want_turn == 1 || want_turn == 2) begin      // taken some lines before the old picture has ended
      was = 1; forever begin @(negedge pix_clk); if (vsync && !was) break; was = vsync; end
    end
    was = 1; forever begin @(negedge pix_clk); if (de) break; end
    k = 0;
    while (k < 1280 * 720) begin
      if (de) begin
        int px, n; logic [31:0] w; logic [1:0] v;
        int u, l, pitch;                              // picture pixel (u, l) at this signal pixel
        px = k % 1280;
        if (want_turn == 1) begin l = px; u = 719 - k / 1280; pitch = want_two ? 48 : 24; end
        else if (want_turn == 2) begin l = 1279 - px; u = k / 1280; pitch = want_two ? 48 : 24; end
        else begin u = px; l = k / 1280; pitch = want_two ? 80 : 40; end
        n = want_two ? u / 16 : u / 32;
        w = word_of({FB, 3'b0} + 25'(17'((32'(shown) >> 2) + l * pitch + n)));
        v = want_two ? w[31 - 2*(u % 16) -: 2] : {2{w[31 - u % 32]}};
        if (gray !== want_pal[8*v +: 8]) $fatal(1, "pixel %0d,%0d is %h, want %h (turn %0d)", px, k / 1280, gray, want_pal[8*v +: 8], want_turn);
        k++;
      end
      @(negedge pix_clk);
    end
    frames_seen++;
  endtask
  task automatic show(bit two, logic [31:0] pal, logic [31:0] offset, int turn = 0);
    want_two = two; want_pal = pal; want_start = offset & 32'h7FF80; want_turn = turn;
    write(PALETTE, pal); write(START, offset); write(CONTROL, {28'd0, 2'(turn), two, 1'b1});
  endtask

  // BitBLT's registers in the same page: readback, done and its interrupt, busy, the RESET instruction
  task automatic blit_registers;
    write(INTEN, 0); write(STATUS, 32'h13);
    write(DST, 32'h00030005); read(DST, 32'h00030005);
    write(DBASE, 32'hFFFFFFFF); read(DBASE, 32'h7FFE0); read(CONTROL, 0); read(PALETTE, 32'h12345678);
    write(BLIT_SIZE, 0); write(INTEN, 32'h10); if (irq) $fatal(1, "BitBLT interrupt without a command");
    write(COMMAND, 1); read(COMMAND, 0); read(STATUS, 32'h34); if (!irq) $fatal(1, "no BitBLT interrupt");
    write(STATUS, 1); read(STATUS, 32'h34);
    write(STATUS, 32'h10); if (irq_at_end) $fatal(1, "BitBLT interrupt not cleared"); read(STATUS, 32'h24);
    l2_idle = 0; write(BLIT_SIZE, 32'h00010001); write(COMMAND, 0); read(STATUS, 32'h2C);
    write(DST, 0); read(DST, 32'h00030005);
    @(negedge clk) dev_reset = 1; clocks(2); dev_reset = 0; l2_idle = 1; read(DST, 0); read(STATUS, 32'h24); read(INTEN, 0);
    write(PALETTE, 32'h12345678); write(START, 32'hFFFFFFFF); write(INTEN, 32'hFFFFFFFF);
  endtask
  task automatic cleared;
    read(ID, 32'h4E385644); read(CONTROL, 0); read(START, 0); read(PALETTE, 0); read(STATUS, 32'h24); read(INTEN, 0); read(FRAMES, 0);
    for (int o = DST; o <= COMMAND; o += 4) read(o, 0);
    read(SIZE, 32'h80000); if (irq) $fatal(1, "interrupt after reset");
  endtask

  int seed, n, f;
  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    void'($urandom(seed));
    clocks(10); @(negedge pix_clk) pix_reset = 0; @(negedge clk) rst_n = 1; clocks(4);
    cleared();

    // every register
    write(CONTROL, 32'hFFFFFFFC); read(CONTROL, 32'hC);
    write(PALETTE, 32'h12345678); read(PALETTE, 32'h12345678);
    write(START, 32'hFFFFFFFF); read(START, 32'h7FF80);
    write(INTEN, 32'hFFFFFFFF); read(INTEN, 32'h13);
    write(ID, 0); write(SIZE, 0); write(FRAMES, 32'h55); write(STATUS, 32'hFFFFFFFF);
    read(ID, 32'h4E385644); read(SIZE, 32'h80000); read(FRAMES, 0); read(STATUS, 32'h24);
    // refused: other offsets and other sizes, which change nothing
    for (int o = 32; o < 4096; o += 4) if (o < DST || o > COMMAND) begin
      access(0, o); if (!refused) $fatal(1, "read of %h not refused", o);
      access(1, o, '1); if (!refused) $fatal(1, "write of %h not refused", o);
    end
    for (int o = 0; o < 32; o += 4) for (int l = 0; l < 15; l++) begin
      access(1, o, $urandom, 4'(l)); if (!refused) $fatal(1, "size %b at %h not refused", l, o);
      access(0, o, 0, 4'(l)); if (!refused) $fatal(1, "size %b at %h not refused", l, o);
      access(1, DST + o, $urandom, 4'(l)); if (!refused) $fatal(1, "size %b at %h not refused", l, DST + o);
    end
    read(CONTROL, 32'hC); read(PALETTE, 32'h12345678); read(START, 32'h7FF80); read(INTEN, 32'h13);
    write(CONTROL, 0);
    blit_registers();
    // RESET instruction
    write(CONTROL, 3); @(negedge clk) dev_reset = 1; clocks(3); dev_reset = 0; cleared();
    clocks(200); if (dut.scan.enable) $fatal(1, "on after reset");

    // frames in both depths, a picture across the end of the framebuffer
    show(1, 32'hf0a05010, 32'h1280); whole_frame();
    show(0, 32'hc8905818, 32'h2a00); whole_frame();
    show(1, 32'h20406080, 32'h7F000); whole_frame();
    read_any(STATUS); if (got != 32'h25) $fatal(1, "status %h while running", got);
    // the portrait picture, changed while on as the depth is; 3 acts as landscape
    show(1, 32'hf0a05010, 32'h1280, 1); whole_frame(); read(CONTROL, 7);
    show(1, 32'hf0a05010, 32'h1280, 2); whole_frame(); read(CONTROL, 32'hB);
    show(0, 32'hc8905818, 32'h7F000, 1); whole_frame();
    show(0, 32'hc8905818, 32'h2a00, 2); whole_frame();
    show(1, 32'h20406080, 32'h2a00, 3); whole_frame(); read(CONTROL, 32'hF);
    show(1, 32'h20406080, 32'h7F000); whole_frame();
    write(STATUS, 2);
    read_any(FRAMES); f = int'(got); taken(); taken(); read(FRAMES, 32'(f + 2));

    // writes that change nothing leave the picture alone
    n = falls;
    fork
      whole_frame();
      begin for (int i = 0; i < 200; i++) begin clocks($urandom_range(3000)); write(CONTROL, 3); write(PALETTE, want_pal); write(START, want_start); end end
    join
    if (falls != n) $fatal(1, "a write that changes nothing switched the picture off");

    // frame interrupt
    write(STATUS, 1); write(INTEN, 1); if (irq) $fatal(1, "interrupt without a cause");
    while (!irq) @(negedge clk);
    read(STATUS, 32'h25);
    write(STATUS, 2); if (!irq_at_end) $fatal(1, "interrupt cleared by another bit");
    write(INTEN, 0); if (irq_at_end) $fatal(1, "masked interrupt still there at the acknowledge");
    read(STATUS, 32'h25); write(INTEN, 2); if (irq) $fatal(1, "frame interrupt while masked");
    write(INTEN, 1); if (!irq_at_end) $fatal(1, "no interrupt after unmasking");
    write(STATUS, 1); if (irq_at_end) $fatal(1, "cleared interrupt still there at the acknowledge");
    read(STATUS, 32'h24);

    // underrun
    write(INTEN, 2); taken(); clocks(2000); if (irq) $fatal(1, "underrun without cause");
    while (!vsync) @(negedge pix_clk);
    taken(); clocks(20000); stopped = 1; clocks(3000); stopped = 0; clocks(3000);
    read_any(STATUS); if (!got[1] || !irq) $fatal(1, "no underrun: %h", got);
    write(STATUS, 2); if (irq_at_end) $fatal(1, "underrun interrupt not cleared");
    clocks(3000); read_any(STATUS); if (got[1]) $fatal(1, "underrun back without a new one");
    write(CONTROL, 0); clocks(200); show(1, 32'hf0a05010, 0); taken(); clocks(20000);
    stopped = 1; clocks(3000); stopped = 0; read_any(STATUS); if (!got[1]) $fatal(1, "no second underrun");
    write(STATUS, 3); write(INTEN, 0);

    // CONTROL and PALETTE at random times, close together and far apart
    write(CONTROL, 0); clocks(200);
    for (int i = 0; i < 4000; i++) begin
      case ($urandom_range(5))
        0: write(CONTROL, $urandom_range(3));
        1: write(CONTROL, {28'd0, 2'($urandom), 1'($urandom), 1'b1});
        2: write(PALETTE, $urandom_range(1) != 0 ? $urandom : 32'hf0a05010);
        3: write(START, $urandom);
        4: read_any(STATUS);
        5: if ($urandom_range(20) == 0) begin @(negedge clk) dev_reset = 1; clocks(1 + $urandom_range(5)); dev_reset = 0; end
      endcase
      case ($urandom_range(9))
        0: clocks($urandom_range(5000));
        1, 2, 3: clocks(50 + $urandom_range(100));
        default: clocks($urandom_range(3));
      endcase
      if (i % 1000 == 999) begin                    // after any history: the written values are reached and shown
        show(1'($urandom), $urandom | 32'h01010101, $urandom, $urandom_range(3));
        clocks(300);
        if (!dut.scan.enable || dut.scan.depth2 !== want_two || dut.scan.turn !== 2'(want_turn) || dut.scan.palette !== want_pal) $fatal(1, "written values not reached");
        write(STATUS, 3); whole_frame(); read_any(STATUS); if (got[1]) $fatal(1, "underrun after random writes");
      end
    end
    write(CONTROL, 0); clocks(2); if (dut.scan.enable) $fatal(1, "not off");
    if (changes < 100 || falls < 100) $fatal(1, "%0d changes, %0d times off", changes, falls);
    $display("PASS display seed=%0d half=%0.1f ns: %0d whole frames, %0d times off, %0d changes of depth or palette",
      seed, half, frames_seen, falls, changes);
    $finish;
  end
  initial begin #2s; $fatal(1, "timeout"); end
endmodule
