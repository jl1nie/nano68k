// The whole 138K system with a card model and a memory: does the boot ROM start the card's image, or say why not?
// +card=HEX (from sector 8) +says=TEXT (_ for blank) +code=HEX: what must be printed, and the progress code then
// +times=N: how often. Faults: +poke=BYTE +crc=BLOCK +crctimes=N +dead +notready +old +stuck=BIT +dq=BIT +noirq +nmi; +again: insert card, then Ctrl-R; +keys=HEX +rom=HEX
`timescale 1ns/1ps
module tb_m138k;
  parameter int RAM = 32'h0008_0000;
  logic clk = 0, rst_n = 0; always #20 clk = !clk;
  longint cyc = 0; always @(posedge clk) cyc <= cyc + 1;
  logic [15:0] keys = 16'h8000; logic [7:0] progress; logic stopped, panicked, uart_rx = 1, uart_tx;
  logic sd_clk, sd_cmd_o, sd_cmd_oe, c_cmd_o, c_cmd_oe; logic [3:0] sd_dat_o, sd_dat_oe, c_dat_o, c_dat_oe;
  wire cmd = sd_cmd_oe ? sd_cmd_o : c_cmd_oe ? c_cmd_o : 1'b1; wire [3:0] dat = (sd_dat_o & sd_dat_oe) | (c_dat_o & c_dat_oe) | ~(sd_dat_oe | c_dat_oe);
  logic m_reset, m_valid, m_write, m_ready = 0, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  m138k_system #(.RAM_BYTES(RAM)) dut(.clk, .rst_n, .keys, .progress, .stopped, .panicked, .uart_rx, .uart_tx, .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i(cmd), .sd_dat_o, .sd_dat_oe, .sd_dat_i(dat),
    .m_reset, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata, .m_be, .m_rdata);
  sd_native #(.SIZE(262144)) card(.sclk(sd_clk), .cmd, .dat, .cmd_o(c_cmd_o), .cmd_oe(c_cmd_oe), .dat_o(c_dat_o), .dat_oe(c_dat_oe));

  // memory, 16 clocks; with an address line stuck at 0 or a data line stuck at 1
  logic [255:0] mem [RAM / 32]; int stuck = -1, dq = -1, left = 0; logic rd = 0; logic [26:5] q, x;
  always @(posedge clk) begin
    m_rvalid <= 0; m_ready <= 0;
    if (left > 1) left--; else if (left == 1) begin left = 0; if (rd) begin m_rvalid <= 1; m_rdata <= mem[q]; if (dq >= 0) for (int i = 0; i < 8; i++) m_rdata[32*i + dq] <= 1; end end
    else if (m_valid && !m_ready) m_ready <= 1;
    if (m_valid && m_ready) begin
      x = m_addr; if (stuck >= 5) x[stuck] = 0; if (x >= RAM / 32) $fatal(1, "memory address %h", {x, 5'd0});
      left = 14; rd = !m_write; q = x; if (m_write) for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[x][255 - 8*i -: 8] = m_wdata[255 - 8*i -: 8];
    end
  end

  // terminal
  string text = "", says = "image ok", s; int code = 'h0C, times = 1, seen = 0; logic [7:0] b;
  initial forever begin
    @(negedge uart_tx); repeat (217 + 108) @(posedge clk); for (int i = 0; i < 8; i++) begin b[i] = uart_tx; repeat (217) @(posedge clk); end
    if (!uart_tx) $fatal(1, "no stop bit"); if (b == 8'h0A) $display("%0.1f ms: %s", real'(cyc) / 25000, text); if (b == 8'h0A) text = ""; else if (b != 8'h0D) text = {text, string'(b)};
    if (text == says && b != 8'h0D) seen++;
  end
  task automatic key(logic [7:0] c); uart_rx = 0; repeat (217) @(posedge clk); for (int i = 0; i < 8; i++) begin uart_rx = c[i]; repeat (217) @(posedge clk); end uart_rx = 1; repeat (434) @(posedge clk); endtask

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
    $display("PASS after %0d clocks, %0d card commands", cyc, card.commands); $finish;
  end
endmodule
