// Tang Console 138K: DDR3 memory test alone. Contract: docs/memory/ddr3.md; how to build it: README.md.
// The controller, its PLL (Gowin_PLL) and PLL_INIT are not in this repository; build.tcl takes them from a directory.
module ddrtest (
  input  logic        clk,                        // 50 MHz
  input  logic        key,                        // 1 while pressed: system reset; the controller keeps running
  output logic        uart_tx, led,              // the LED lights when driven high
  output logic [14:0] ddr_addr,
  output logic [2:0]  ddr_bank,
  output logic        ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n,
  output logic [3:0]  ddr_dm,
  inout  wire  [31:0] ddr_dq,
  inout  wire  [3:0]  ddr_dqs, ddr_dqs_n
);
  // ---- clocks. The controller's PLL is never reset from here (PLL_INIT's own steps aside), and the controller's reset
  // is released 256 clocks after that PLL's lock. pll_stop gates the memory clock, which runs during that reset.
  wire cpu_clk, cpu_lock, memory_clk, mem_lock, pll_stop, dclk;
  logic [1:0] lock_s = '0; logic [7:0] after_lock = '0; logic ip_rst_n = 1'b0;
  always_ff @(posedge clk) begin
    lock_s <= {lock_s[0], mem_lock};
    if (!lock_s[1]) after_lock <= '0; else if (after_lock != '1) after_lock <= after_lock + 8'd1;
    ip_rst_n <= lock_s[1] && after_lock == '1;
  end
  cpu_pll cpu_pll(.clkin(clk), .clk(cpu_clk), .lock(cpu_lock));
  Gowin_PLL Gowin_PLL_inst(.lock(mem_lock), .clkout0(), .clkout1(), .clkout2(memory_clk), .clkin(clk), .init_clk(clk),
    .reset(1'b0), .enclk0(1'b1), .enclk1(1'b1), .enclk2(!ip_rst_n || pll_stop));
  wire rst_n = ip_rst_n && cpu_lock;              // of the bridge and the test

  // ---- system reset, in cpu_clk: at power-on and while the key is down, and 10 ms longer
  logic [2:0] key_s = '0; logic [17:0] held = '0; logic m_reset = 1'b1;
  always_ff @(posedge cpu_clk) begin
    key_s <= {key_s[1:0], key};
    if (key_s[2]) held <= '0; else if (held != '1) held <= held + 18'd1;
    m_reset <= held != '1;
  end

  wire calibrated, lost, m_valid, m_write, m_ready, m_rvalid;
  wire [26:5] m_addr; wire [255:0] m_wdata, m_rdata; wire [31:0] m_be;
  wire init_calib_complete, cmd_ready, wr_data_rdy, rd_data_valid, cmd_en, wr_data_en, wr_data_end;
  wire [255:0] rd_data, wr_data; wire [2:0] cmd; wire [28:0] addr; wire [31:0] wr_data_mask;

  ddr3_bridge bridge(.clk(cpu_clk), .m_reset, .rst_n, .calibrated, .lost, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr,
    .m_wdata, .m_be, .m_rdata, .dclk, .init_calib_complete, .cmd_ready, .wr_data_rdy, .rd_data_valid, .rd_data,
    .cmd_en, .wr_data_en, .wr_data_end, .cmd, .addr, .wr_data, .wr_data_mask);

  ddr3_tester test(.clk(cpu_clk), .por_n(rst_n), .m_reset, .calibrated, .lost, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr,
    .m_wdata, .m_be, .m_rdata, .uart_tx, .led);

  DDR3_Memory_Interface_Top u_ddr3 (
    .clk(clk), .rst_n(ip_rst_n), .memory_clk, .pll_lock(mem_lock), .pll_stop, .clk_out(dclk), .ddr_rst(), .init_calib_complete,
    .cmd_ready, .cmd, .cmd_en, .addr, .wr_data_rdy, .wr_data, .wr_data_en, .wr_data_end, .wr_data_mask,
    .rd_data, .rd_data_valid, .rd_data_end(), .sr_req(1'b0), .ref_req(1'b0), .sr_ack(), .ref_ack(), .burst(1'b0),
    .O_ddr_addr(ddr_addr), .O_ddr_ba(ddr_bank), .O_ddr_cs_n(ddr_cs), .O_ddr_ras_n(ddr_ras), .O_ddr_cas_n(ddr_cas),
    .O_ddr_we_n(ddr_we), .O_ddr_clk(ddr_ck), .O_ddr_clk_n(ddr_ck_n), .O_ddr_cke(ddr_cke), .O_ddr_odt(ddr_odt),
    .O_ddr_reset_n(ddr_reset_n), .O_ddr_dqm(ddr_dm), .IO_ddr_dq(ddr_dq), .IO_ddr_dqs(ddr_dqs), .IO_ddr_dqs_n(ddr_dqs_n));
endmodule
