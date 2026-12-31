// Random traffic for l2_cache against a reference memory. Contract: docs/memory/l2.md. +seed +mode +n
// mode 0: fixed memory, latency targets checked; 1: random memory; 2: also idle gaps and the whole address range
`timescale 1ns/1ps
module tb_l2;
  logic clk = 0, rst_n = 0; always #5 clk = !clk;
  localparam int WORDS = 1 << 25, LAT = 6;
  logic [31:0] mem[WORDS], ref_mem[WORDS];
  logic valid = 0, ready, write = 0, burst = 0, bypass = 0, ack; logic [26:2] addr = 0; logic [31:0] wdata = 0, rdata; logic [3:0] be = 0;
  logic m_valid, m_ready = 0, m_write, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  l2_cache dut(.*);
  int seed = 1, mode = 0, n = 200000, fast = 0, slow = 0, stores = 0, wait_left = 0; longint cyc = 0;
  logic outstanding = 0, held = 0; logic [26:5] r_line; logic [310:0] h;
  wire [310:0] now_ = {m_write, m_addr, m_write ? m_wdata : 256'd0, m_write ? m_be : 32'd0};

  always @(posedge clk) begin                       // memory: requests in order, one read at a time
    cyc <= cyc + 1; m_rvalid <= 0;
    m_ready <= mode == 0 ? 1'b1 : $urandom_range(3) != 0;
    if (held && (!m_valid || now_ !== h)) $fatal(1, "memory request changed before ready");
    held <= m_valid && !m_ready; h <= now_;
    if (outstanding && wait_left > 0) wait_left--;
    if (m_valid && m_ready) begin
      if (m_write) begin
        stores++;
        for (int i = 0; i < 8; i++) for (int k = 0; k < 4; k++)
          if (m_be[31 - 4*i - k]) mem[{m_addr, 3'(i)}][31 - 8*k -: 8] = m_wdata[255 - 32*i - 8*k -: 8];
      end else begin
        if (outstanding) $fatal(1, "second read while one is outstanding");
        outstanding = 1; r_line = m_addr; wait_left = mode == 0 ? LAT - 1 : $urandom_range(12);
      end
    end
    if (outstanding && wait_left == 0) begin
      m_rvalid <= 1; outstanding = 0;
      for (int i = 0; i < 8; i++) m_rdata[255 - 32*i -: 32] <= mem[{r_line, 3'(i)}];
    end else if (!m_rvalid) m_rdata <= {8{$urandom}};
  end

  longint first;
  task automatic access(logic wr, bu, by, logic [26:2] a, logic [3:0] b);
    automatic logic [26:2] x = a; automatic logic [31:0] d; automatic longint t0;
    // driven and sampled at the falling edge; what is high there counts at the next rising edge
    valid = 1; write = wr; burst = bu; bypass = by; addr = a; be = b; d = $urandom; wdata = d;
    while (!ready) @(negedge clk); t0 = cyc; @(negedge clk);
    valid = 0; addr = 25'($urandom); be = 4'($urandom); write = 1'($urandom); burst = 1'($urandom); bypass = 1'($urandom);
    for (int i = 0; i < (bu ? 4 : 1); i++) begin
      while (!ack) begin @(negedge clk); if (cyc - t0 > 500) $fatal(1, "no ack: %h write %0d burst %0d bypass %0d", a, wr, bu, by); end
      if (i == 0) first = cyc - t0; else if (mode == 0 && cyc - t0 != first + i) $fatal(1, "gap in a burst at %h", a);
      if (wr) begin
        for (int k = 0; k < 4; k++) if (bu || b[3-k]) ref_mem[x][31 - 8*k -: 8] = d[31 - 8*k -: 8];
      end else if (rdata !== ref_mem[x]) $fatal(1, "read %h beat %0d: got %h, want %h", x, i, rdata, ref_mem[x]);
      x[3:2] = x[3:2] + 2'd1; @(negedge clk); d = $urandom; wdata = d;
    end
    if (first == 2) fast++; else slow++;
  endtask

  logic [26:2] a; logic wr, bu; int hot; longint c0;
  initial begin
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("mode=%d", mode)); void'($value$plusargs("n=%d", n));
    void'($urandom(seed));
    for (int i = 0; i < WORDS; i++) begin mem[i] = 32'(i) * 32'h9E3779B1 ^ 32'hA5C3; ref_mem[i] = mem[i]; end
    repeat (5) @(negedge clk); rst_n = 1;
    if (mode == 0) begin                            // latency: miss, hit, neighbour half, dirty victim
      for (int s = 0; s < 64; s++) for (int t = 0; t < 9; t++) begin
        a = {12'(t * 273), 10'(s * 16), 3'(s)};
        repeat (20) @(negedge clk);
        access(0, s[0], 0, a, 15); if (first > LAT + 3) $fatal(1, "miss takes %0d", first);
        access(0, 1, 0, a ^ 25'd4, 15); if (first != 2) $fatal(1, "hit in the other half takes %0d", first);
        access(1, s[1], 0, a, 15); if (first != 2) $fatal(1, "write hit takes %0d", first);
      end
      for (int s = 0; s < 64; s++) begin
        repeat (20) @(negedge clk); access(1, 1, 0, {12'(s + 3000), 10'd777, 3'd0}, 15);
        if (first > 4) $fatal(1, "stored half line takes %0d", first);
      end
    end
    for (int i = 0; i < n; i++) begin
      if (i % 5000 == 0) hot = $urandom_range(1021);
      a = 25'($urandom);
      if (mode != 2 || $urandom_range(3) != 0) begin
        a[14:5] = 10'(hot + $urandom_range(2));     // few sets, 7 tags that differ in one bit each
        a[26:15] = $urandom_range(5) == 0 ? 12'h0A0 : 12'h0A0 ^ (12'd1 << $urandom_range(11));
      end
      wr = 1'($urandom); bu = 1'($urandom);
      if (a[26:23] == 4'hF) a[26:23] = 4'h7;
      if ($urandom_range(9) == 0) access(wr, bu, 1, {4'hF, a[22:2]} & {15'h7801, 10'h3FF}, 4'($urandom));
      else access(wr, bu, 0, a, 4'($urandom));
      if (mode == 2 && $urandom_range(3) == 0) repeat ($urandom_range(20)) @(negedge clk);
    end
    // five other tags in every set push out all dirty lines; then memory must equal the reference
    for (int s = 0; s < 1024; s++) for (int t = 0; t < 5; t++) access(0, 0, 0, {12'(12'h500 + t), 10'(s), 3'd0}, 15);
    repeat (100) @(negedge clk);
    for (int i = 0; i < WORDS; i++) if (mem[i] !== ref_mem[i]) $fatal(1, "memory %h: %h, want %h", i * 4, mem[i], ref_mem[i]);
    rst_n = 0; @(negedge clk); rst_n = 1;         // reset empties the cache
    c0 = cyc; access(0, 1, 0, 25'h1234, 15); if (cyc - c0 < 1024) $fatal(1, "accepted before the tags were cleared");
    $display("PASS mode %0d seed %0d: %0d requests, %0d in two clocks, %0d lines written back", mode, seed, fast + slow, fast, stores);
    $finish;
  end
endmodule
