// The fault sweep with bus040 and l2_cache between the AP68040 and memory. Same options and END line as tb_ap040.sv.
`timescale 1ns/1ps
module tb_sys040;
  logic clk = 0, rst_n = 0; always #5 clk = !clk;
  localparam int WORDS = 524288;                    // 2 MiB
  logic [31:0] mem[0:WORDS-1];
  logic [31:0] a, d_o, d_i, pc; logic [1:0] siz, tt; logic [2:0] tm; logic rw_n, ts_n, lock_n, halted, ta_n, tea_n, tci_n, tbi_n, avec_n; logic [2:0] ipl_n = 7;
  ap68040 cpu(.clk, .bclk_en(1'b1), .rsti_n(rst_n), .a_i('1), .ts_n_i(1'b1), .rw_n_i(1'b1), .siz_i('0), .tt_i('0), .sc('0),
    .d_i, .ta_n, .tea_n, .tci_n, .tbi_n, .ipl_n, .avec_n, .bg_n(1'b0), .bb_n_i(1'b1), .cdis_n(1'b1), .mdis_n(1'b1),
    .a_o(a), .a_oe(), .mi_n(), .ta_n_o(), .ta_oe(), .d_o, .d_oe(), .rw_n, .siz, .tt, .tm, .tln(), .upa(), .ciout_n(),
    .lock_n, .locke_n(), .ts_n, .tip_n(), .br_n(), .bb_n_o(), .bb_oe(), .rsto_n(), .ipend_n(), .pst(), .dbg_pc(pc),
    .dbg_retire(), .dbg_rinfo(), .dbg_xgo(), .dbg_xvec(), .dbg_xpc(), .dbg_hfgo(), .dbg_hfld(), .dbg_hfa(), .dbg_hff(),
    .dbg_hfpc(), .dbg_ev(), .dbg_evpc(), .dbg_halted(halted));
  // DMA reads and rewrites single long words of a page of its own and copies nothing; it only takes turns
  logic dma_valid = 0, dma_ready, dma_ack; logic [26:2] dma_addr = 0; logic [31:0] dma_wdata = 0; logic dma_write = 0;
  logic dev_valid, dev_write, dev_rom, dev_ack = 0; logic [31:0] dev_addr, dev_wdata, dev_rdata = 0; logic [3:0] dev_be;
  logic l2_valid, l2_write, l2_burst, l2_bypass, l2_ready, l2_ack; logic [26:2] l2_addr; logic [31:0] l2_wdata, l2_rdata; logic [3:0] l2_be;
  logic m_valid, m_ready = 0, m_write, m_rvalid = 0; logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata = 0; logic [31:0] m_be;
  bus040 #(.RAM_BYTES(WORDS * 4), .FB_BYTES(0), .DEV_BASE(32'h00F0_0000), .DEV_LAST(32'h00F0_0FFF)) bus(.*, .overlay(1'b0), .dma_burst(1'b0), .dma_be(4'hF), .dev_err(1'b0));
  l2_cache l2_c(.clk, .rst_n, .valid(l2_valid), .ready(l2_ready), .write(l2_write), .burst(l2_burst), .bypass(l2_bypass), .addr(l2_addr),
    .wdata(l2_wdata), .be(l2_be), .ack(l2_ack), .rdata(l2_rdata), .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);
  `include "../l2_peek.svh"

  int maxwait = 0, seed = 1, devreads = 0, irqs = 0, irqwait = 0, left = 0, dmas = 0, protocol = 0, dstate = 0; longint cyc = 0, limit = 400_000_000;
  logic irqon = 0, irqreq = 0, done = 0, outstanding = 0; logic [26:5] line; logic [31:0] dval[256];
  always @(posedge clk) if (rst_n) begin
    cyc <= cyc + 1; m_rvalid <= 0; m_ready <= $urandom_range(3) != 0; dev_ack <= 0;
    if (outstanding && left > 0) left--;
    if (m_valid && m_ready) begin
      if (m_write) begin for (int i = 0; i < 32; i++) if (m_be[31-i]) mem[{m_addr[20:5], 3'(i / 4)}][31 - 8*(i % 4) -: 8] = m_wdata[255 - 8*i -: 8]; end
      else begin outstanding = 1; line = m_addr; left = $urandom_range(maxwait); end
    end
    if (outstanding && left == 0) begin m_rvalid <= 1; outstanding = 0; for (int i = 0; i < 8; i++) m_rdata[255 - 32*i -: 32] <= mem[{line[20:5], 3'(i)}]; end
    if (irqon && !irqreq) begin if (irqwait == 0) begin irqreq <= 1; irqwait <= $urandom_range(400, 20); end else irqwait <= irqwait - 1; end
    if (dev_valid && !dev_ack && $urandom_range(3) != 0) begin
      dev_ack <= 1; dev_rdata <= dev_addr[11:2] == 10'h200 ? devreads : 32'h5A5A1234;
      if (!dev_write) begin if (dev_addr[11:2] == 0) devreads <= devreads + 1; end
      else case (dev_addr[11:2])
        10'h201: begin irqon <= dev_wdata[0]; if (!dev_wdata[0]) irqreq <= 0; end
        10'h202: begin irqreq <= 0; irqs <= irqs + 1; end
        10'h203: done <= 1;
        default: ;
      endcase
    end
    ipl_n <= irqreq ? 3'd3 : 3'd7;
    // DMA in 1F8000-1F83FF: write, later read and compare
    case (dstate)
      0: if ($urandom_range(30) == 0) begin dma_valid <= 1; dma_write <= !dma_write; if (!dma_write) begin dma_addr <= 25'h7E000 + 25'($urandom_range(255)); dma_wdata <= $urandom; end dstate = 1; end
      1: if (dma_ready) begin dma_valid <= 0; dstate = 2; if (!lock_n) protocol++; end
      default: if (dma_ack) begin dmas++; dstate = 0; if (!dma_write && l2_rdata !== dma_wdata) begin protocol++; $display("DMA read %h, want %h", l2_rdata, dma_wdata); end end
    endcase
  end

  string prog, dump; logic [31:0] p, v; int f;
  initial begin
    for (int i = 0; i < WORDS; i++) mem[i] = 0;
    if (!$value$plusargs("prog=%s", prog)) $fatal(1, "no program"); $readmemh(prog, mem);
    void'($value$plusargs("wait=%d", maxwait)); void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("limit=%d", limit)); void'($urandom(seed));
    if ($value$plusargs("first=%h", p)) mem['h7F00/4] = p; if ($value$plusargs("last=%h", p)) mem['h7F04/4] = p;
    if ($value$plusargs("mode=%h", p)) mem['h7F08/4] = p; if ($value$plusargs("irq=%h", p)) mem['h7F0C/4] = p;
    if ($value$plusargs("sr=%h", p)) mem['h7F10/4] = p;
    repeat (20) @(posedge clk); rst_n <= 1;
    while (!done && cyc < limit && !(halted && cyc > 3000)) @(posedge clk);
    repeat (200) @(posedge clk); while (!l2_ready || l2_c.store_pending) @(negedge clk);
    $display("END done=%0d halted=%0d clocks=%0d irq=%0d devreads=%0d dma=%0d protocol=%0d pc=%h", done, halted, cyc, irqs, devreads, dmas, protocol, pc);
    if ($value$plusargs("dump=%s", dump)) begin
      f = $fopen(dump, "wb");
      for (int i = 0; i < WORDS; i++) begin v = ramword(32'(i) * 4); $fwrite(f, "%u", {v[7:0], v[15:8], v[23:16], v[31:24]}); end
      $fclose(f);
    end
    $finish;
  end
endmodule
