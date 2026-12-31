// The 138K computer without memory controller and pins: AP68040, bus adapter, L2, devices, boot ROM.
// Contracts: docs/system/bus040.md and docs/system/m138k-devices.md. ap68040 comes from the pinned clone.
module m138k_system #(
  parameter int NS = 40, NUM = 0, DEN = 1,          // length of a clock in ns: NS + NUM/DEN
  parameter logic [31:0] CLOCK_HZ = 25_000_000, RAM_BYTES = 32'h0800_0000
) (
  input  logic         clk, rst_n,
  input  logic [15:0]  keys,
  output logic [7:0]   progress,
  output logic         stopped, panicked,
  input  logic         uart_rx,
  output logic         uart_tx,
  output logic         sd_clk, sd_cmd_o, sd_cmd_oe,
  input  logic         sd_cmd_i,
  output logic [3:0]   sd_dat_o, sd_dat_oe,
  input  logic [3:0]   sd_dat_i,
  // memory: L2's port. m_reset is long enough for a request on its way to end
  output logic         m_reset, m_valid, m_write,
  input  logic         m_ready, m_rvalid,
  output logic [26:5]  m_addr,
  output logic [255:0] m_wdata,
  output logic [31:0]  m_be,
  input  logic [255:0] m_rdata
);
  // ---- reset: from outside or by command, 1023 clocks
  logic [9:0] count; logic run, restart;
  always_ff @(posedge clk)
    if (!rst_n || (run && restart)) begin count <= 0; run <= 0; end
    else if (count != '1) count <= count + 1'b1;
    else run <= 1;
  assign m_reset = !run;
  logic rsto_n; wire dev_reset = !rsto_n;

  // ---- CPU
  logic [31:0] a, d_o, d_i; logic [1:0] siz, tt; logic [2:0] tm, ipl_n; logic rw_n, ts_n, lock_n, ta_n, tea_n, tci_n, tbi_n, avec_n;
  ap68040 cpu(.clk, .bclk_en(1'b1), .rsti_n(run), .a_i('1), .ts_n_i(1'b1), .rw_n_i(1'b1), .siz_i('0), .tt_i('0), .sc('0),
    .d_i, .ta_n, .tea_n, .tci_n, .tbi_n, .ipl_n, .avec_n, .bg_n(1'b0), .bb_n_i(1'b1), .cdis_n(!overlay), .mdis_n(1'b1),
    .a_o(a), .a_oe(), .mi_n(), .ta_n_o(), .ta_oe(), .d_o, .d_oe(), .rw_n, .siz, .tt, .tm, .tln(), .upa(), .ciout_n(),
    .lock_n, .locke_n(), .ts_n, .tip_n(), .br_n(), .bb_n_o(), .bb_oe(), .rsto_n, .ipend_n(), .pst(), .dbg_pc(),
    .dbg_retire(), .dbg_rinfo(), .dbg_xgo(), .dbg_xvec(), .dbg_xpc(), .dbg_hfgo(), .dbg_hfld(), .dbg_hfa(), .dbg_hff(),
    .dbg_hfpc(), .dbg_ev(), .dbg_evpc(), .dbg_halted());

  // ---- bus and memory
  logic overlay, dma_valid, dma_write, dma_burst, dma_ready, dma_ack; logic [26:2] dma_addr; logic [31:0] dma_wdata; logic [3:0] dma_be;
  logic dev_valid, dev_write, dev_rom, dev_ack, dev_err; logic [31:0] dev_addr, dev_wdata, dev_rdata; logic [3:0] dev_be;
  logic l2_valid, l2_write, l2_burst, l2_bypass, l2_ready, l2_ack; logic [26:2] l2_addr; logic [31:0] l2_wdata, l2_rdata; logic [3:0] l2_be;
  bus040 #(.RAM_BYTES(RAM_BYTES), .FB_BYTES(0)) adapter(.clk, .rst_n(run), .overlay, .a, .d_o, .siz, .tt, .tm, .rw_n, .ts_n, .lock_n,
    .d_i, .ta_n, .tea_n, .tci_n, .tbi_n, .avec_n, .dma_valid, .dma_write, .dma_burst, .dma_ready, .dma_ack, .dma_addr, .dma_wdata, .dma_be,
    .dev_valid, .dev_write, .dev_rom, .dev_addr, .dev_wdata, .dev_be, .dev_ack, .dev_err, .dev_rdata,
    .l2_valid, .l2_write, .l2_burst, .l2_bypass, .l2_ready, .l2_ack, .l2_addr, .l2_wdata, .l2_be, .l2_rdata);
  l2_cache l2_c(.clk, .rst_n(run), .valid(l2_valid), .ready(l2_ready), .write(l2_write), .burst(l2_burst), .bypass(l2_bypass), .addr(l2_addr),
    .wdata(l2_wdata), .be(l2_be), .ack(l2_ack), .rdata(l2_rdata), .m_valid, .m_ready, .m_write, .m_addr, .m_wdata, .m_be, .m_rvalid, .m_rdata);

  // ---- devices
  logic x_valid, x_ack, x_err; logic [31:0] x_rdata, irq [1:6];
  logic s_ack, s_err, s_irq, s_idle, d_ack, d_err, d_irq, d_idle, o_ack, o_err; logic [31:0] s_rdata, d_rdata, rom_q;
  wire serial_sel = x_valid && !dev_rom && dev_addr[31:12] == 20'hFF020;
  wire sd_sel = x_valid && !dev_rom && dev_addr[31:12] == 20'hFF021;
  wire rom_sel = x_valid && (dev_rom || dev_addr[31:16] == 16'hFFFF);
  wire other = x_valid && !serial_sel && !sd_sel;
  always_comb begin
    for (int i = 1; i <= 6; i++) irq[i] = 0;
    irq[5][0] = s_irq; irq[3][0] = d_irq;
  end
  virt_devices #(.NS(NS), .NUM(NUM), .DEN(DEN), .CLOCK_HZ(CLOCK_HZ), .RAM_BYTES(RAM_BYTES)) devices(.clk, .rst_n(run), .dev_reset,
    .dev_valid, .dev_write, .dev_rom, .dev_addr, .dev_wdata, .dev_be, .dev_ack, .dev_err, .dev_rdata, .x_valid, .x_ack, .x_err, .x_rdata,
    .irq, .ipl_n, .drained(s_idle && d_idle), .keys, .key_down(|keys[14:0]), .overlay, .restart, .stopped, .panicked, .progress);
  serial #(.CLOCK_HZ(CLOCK_HZ)) console(.clk, .rst_n(run), .dev_reset, .sel(serial_sel), .we(dev_write), .addr(dev_addr[11:0]), .be(dev_be),
    .wdata(dev_wdata), .ack(s_ack), .err(s_err), .rdata(s_rdata), .irq(s_irq), .idle(s_idle), .rxd(uart_rx), .txd(uart_tx));
  sd_host #(.RAM_BYTES(RAM_BYTES)) card(.clk, .rst_n(run), .dev_reset, .sel(sd_sel), .we(dev_write), .addr(dev_addr[11:0]), .be(dev_be),
    .wdata(dev_wdata), .ack(d_ack), .err(d_err), .rdata(d_rdata), .irq(d_irq), .idle(d_idle), .dma_valid, .dma_write, .dma_burst, .dma_ready,
    .dma_ack, .dma_addr, .dma_wdata, .dma_be, .dma_rdata(l2_rdata), .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i, .sd_dat_o, .sd_dat_oe, .sd_dat_i);
  boot_rom040 rom(.clk, .a(dev_addr[12:2]), .q(rom_q));
  // The ROM can be read in any size. Writing it, or an address without a device, is a bus error.
  always_ff @(posedge clk) begin
    o_ack <= other && !o_ack && !o_err && rom_sel && !dev_write;
    o_err <= other && !o_ack && !o_err && !(rom_sel && !dev_write);
    if (!run) begin o_ack <= 0; o_err <= 0; end
  end
  assign x_ack = s_ack || d_ack || o_ack;
  assign x_err = s_err || d_err || o_err;
  assign x_rdata = s_ack ? s_rdata : d_ack ? d_rdata : rom_q;
endmodule
