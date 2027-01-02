// T4, the computer: m138k_system on DDR3, HDMI, SD card and serial port. Contract: docs/system/console138k.md, Test
// circuits. Build: scripts/console138k.sh system (README.md here).
// The DDR3 controller, its PLL (Gowin_PLL) and PLL_INIT are not in this repository, nor is the CPU (ap68040).
module system #(
  parameter int SECOND = 50_000_000,          // clocks of clk in a second (smaller in the bench, as the next two)
  parameter int DEBOUNCE = 500_000,           // of the key: 10 ms
  parameter int CALIB_WAIT = 5_000_000,       // of ddr3_bridge, in clocks of clk_out: 50 ms
  parameter int DIVISOR = 434,                // of the printer in reset: 115,200 baud
  parameter logic [31:0] RAM_BYTES = 32'h0800_0000    // of the DDR3 memory the computer uses; smaller for tests (B7)
) (
  input  logic        clk,                    // 50 MHz
  input  logic        key_n,                  // AA13, 0 while pressed
  input  logic        uart_rx,
  output logic        uart_tx, led,           // the LED lights when driven high
  output logic        hdmi_5v,                // K14: the monitor sees nothing without it
  output wire         tmds_clk_p, tmds_clk_n,
  output wire  [2:0]  tmds_d_p, tmds_d_n,
  output wire         sd_clk,
  inout  wire         sd_cmd,
  inout  wire  [3:0]  sd_dat,
  output logic [14:0] ddr_addr,
  output logic [2:0]  ddr_bank,
  output logic        ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n,
  output logic [3:0]  ddr_dm,
  inout  wire  [31:0] ddr_dq,
  inout  wire  [3:0]  ddr_dqs, ddr_dqs_n
);
  assign hdmi_5v = 1'b1;

  logic [15:0] por = '0;
  always_ff @(posedge clk) if (!por[15]) por <= por + 16'd1;
  wire reset = !por[15];

  // ---- DDR3 clocks, as in ddrtest.sv: the controller's PLL is never reset from here, and the controller's reset is
  // released 256 clocks after that PLL's lock. pll_stop gates the memory clock, which runs during that reset.
  wire cpu_clk, cpu_lock, memory_clk, mem_lock, pll_stop, dclk;
  logic [1:0] lock_s = '0; logic [7:0] after_lock = '0; logic ip_rst_n = 1'b0;
  always_ff @(posedge clk) begin
    lock_s <= {lock_s[0], mem_lock};
    if (!lock_s[1]) after_lock <= '0; else if (after_lock != '1) after_lock <= after_lock + 8'd1;
    ip_rst_n <= lock_s[1] && after_lock == '1;
  end
  tc_pll_cpu pll_cpu(.clkin(clk), .clk(cpu_clk), .lock(cpu_lock));
  Gowin_PLL Gowin_PLL_inst(.lock(mem_lock), .clkout0(), .clkout1(), .clkout2(memory_clk), .clkin(clk), .init_clk(clk),
    .reset(1'b0), .enclk0(1'b1), .enclk1(1'b1), .enclk2(!ip_rst_n || pll_stop));

  // ---- start, on the 50 MHz clock: the conditions, the key, and a printer which says what is missing
  wire calibrated, lost;
  (* syn_preserve = 1 *) logic [1:0] cpu_lock_s, calibrated_s, lost_s, key_s;
  logic pressed = 1'b0; logic [31:0] differs = '0;
  always_ff @(posedge clk) begin
    cpu_lock_s <= {cpu_lock_s[0], cpu_lock};
    calibrated_s <= {calibrated_s[0], calibrated};
    lost_s <= {lost_s[0], lost};
    key_s <= {key_s[0], !key_n};
    if (key_s[1] == pressed) differs <= '0;
    else if (differs == 32'(DEBOUNCE - 1)) begin differs <= '0; pressed <= key_s[1]; end
    else differs <= differs + 32'd1;
  end
  wire [3:0] missing = {pressed, !calibrated_s[1], !lock_s[1], !cpu_lock_s[1]};
  wire ready = !reset && missing == 4'd0;

  // "waiting:", the names of what is missing, CR LF. Names of what is there are skipped.
  localparam int LEN = 45;
  localparam logic [8*LEN-1:0] TEXT = "waiting: cpu-pll memory-pll calibration key\015\012";
  logic released = 1'b0;                          // the system has the serial line and may run
  logic printing = 1'b0, later = 1'b0, tx_wait = 1'b1;
  logic [31:0] timer = '0; logic [15:0] baud = '0;
  logic [5:0] idx = '0; logic [3:0] bits = '0, told = '0; logic [8:0] shift = '1;
  wire [7:0] ch = TEXT[9'({6'(LEN - 1) - idx, 3'b000}) +: 8];
  wire skipped = (idx >= 6'd8 && idx < 6'd16 && !told[0]) || (idx >= 6'd16 && idx < 6'd27 && !told[1]) ||
                 (idx >= 6'd27 && idx < 6'd39 && !told[2]) || (idx >= 6'd39 && idx < 6'd43 && !told[3]);
  wire between = bits == 4'd0;                    // no character is under way, its stop bit included
  always_ff @(posedge clk) begin
    // first 2 s after power-on or after the system stopped, then once a second
    if (released) begin timer <= '0; later <= 1'b0; end
    else if (timer >= 32'((later ? SECOND : 2 * SECOND) - 1)) begin
      timer <= '0; later <= 1'b1; printing <= 1'b1; idx <= '0; told <= missing;
    end else timer <= timer + 32'd1;
    if (!between) begin
      if (baud == 16'(DIVISOR - 1)) begin baud <= '0; {shift, tx_wait} <= {1'b1, shift}; bits <= bits - 4'd1; end
      else baud <= baud + 16'd1;
    end else if (printing && !ready) begin
      if (!skipped) begin tx_wait <= 1'b0; shift <= {1'b1, ch}; bits <= 4'd10; baud <= '0; end
      if (idx == 6'(LEN - 1)) printing <= 1'b0; else idx <= idx + 6'd1;
    end
    // the line changes hands only between two characters, and the system runs only after that
    if (!ready) released <= 1'b0; else if (between) released <= 1'b1;
    if (ready) printing <= 1'b0;
    if (reset) begin timer <= '0; later <= 1'b0; printing <= 1'b0; bits <= '0; tx_wait <= 1'b1; released <= 1'b0; end
  end

  (* syn_preserve = 1 *) logic [1:0] run_s;
  always_ff @(posedge cpu_clk or negedge released)
    if (!released) run_s <= '0; else run_s <= {run_s[0], 1'b1};

  // LED: off until calibrated, then blinking; on once calibration was lost
  logic [31:0] half = '0; logic phase = 1'b0;
  always_ff @(posedge clk) begin
    if (half >= 32'(SECOND / 2 - 1)) begin half <= '0; phase <= !phase; end else half <= half + 32'd1;
    led <= calibrated_s[1] && (lost_s[1] || phase);
  end

  // ---- video clocks, as in picture.sv. Without them the display side stays in reset and the rest runs.
  wire pix_clk, ser_clk, fast_clk, video_lock, ser_reset;
  tc_pll_video pll_video(.clkin(clk), .pix_clk(), .ser_clk(fast_clk), .lock(video_lock));
  tc_video_clock video_clock(.clk, .fast(fast_clk), .lock(video_lock && !reset), .ser_clk, .pix_clk, .ser_reset);
  (* syn_preserve = 1 *) logic [3:0] pix_s = '1;
  always_ff @(posedge pix_clk or posedge ser_reset)
    if (ser_reset) pix_s <= '1; else pix_s <= {pix_s[2:0], 1'b0};
  wire pix_reset = pix_s[3];

  // ---- the computer
  wire m_reset, m_valid, m_write, m_ready, m_rvalid;
  wire [26:5] m_addr; wire [255:0] m_wdata, m_rdata; wire [31:0] m_be;
  wire sys_tx, sd_cmd_o, sd_cmd_oe; wire [3:0] sd_dat_o, sd_dat_oe;
  wire de, hsync, vsync; wire [7:0] gray;
  m138k_system #(.NS(40), .NUM(0), .DEN(1), .CLOCK_HZ(32'd25_000_000), .HOST_LINK(1'b1), .RAM_BYTES(RAM_BYTES)) computer(
    .clk(cpu_clk), .rst_n(run_s[1]), .keys(16'd0), .progress(), .stopped(), .panicked(), .uart_rx, .uart_tx(sys_tx),
    .sd_clk, .sd_cmd_o, .sd_cmd_oe, .sd_cmd_i(sd_cmd), .sd_dat_o, .sd_dat_oe, .sd_dat_i(sd_dat),
    .pix_clk, .pix_reset, .de, .hsync, .vsync, .gray,
    .usb_clk(cpu_clk), .kbd_report(2'b00), .kbd_modifiers(16'd0), .kbd_keys(96'd0), .mouse_report(2'b00),
    .mouse_btn(16'd0), .mouse_dx(24'd0), .mouse_dy(24'd0), .mouse_wheel(16'd0),
    .m_reset, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata, .m_be, .m_rdata);
  assign uart_tx = released ? sys_tx : tx_wait;
  assign sd_cmd = sd_cmd_oe ? sd_cmd_o : 1'bz;
  for (genvar i = 0; i < 4; i++) begin : g_dat
    assign sd_dat[i] = sd_dat_oe[i] ? sd_dat_o[i] : 1'bz;
  end
  tc_hdmi_tx tx(.pix_clk, .ser_clk, .ser_reset, .reset(pix_reset), .de, .hsync, .vsync, .gray,
    .tmds_clk_p, .tmds_clk_n, .tmds_d_p, .tmds_d_n);

  // ---- memory: neither the key nor anything else of the system resets the controller
  wire init_calib_complete, cmd_ready, wr_data_rdy, rd_data_valid, cmd_en, wr_data_en, wr_data_end;
  wire [255:0] rd_data, wr_data; wire [2:0] cmd; wire [28:0] addr; wire [31:0] wr_data_mask;
  ddr3_bridge #(.CALIB_WAIT(CALIB_WAIT)) bridge(.clk(cpu_clk), .m_reset, .rst_n(ip_rst_n && cpu_lock), .calibrated, .lost,
    .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata, .m_be, .m_rdata, .dclk, .init_calib_complete, .cmd_ready,
    .wr_data_rdy, .rd_data_valid, .rd_data, .cmd_en, .wr_data_en, .wr_data_end, .cmd, .addr, .wr_data, .wr_data_mask);

  DDR3_Memory_Interface_Top u_ddr3 (
    .clk(clk), .rst_n(ip_rst_n), .memory_clk, .pll_lock(mem_lock), .pll_stop, .clk_out(dclk), .ddr_rst(), .init_calib_complete,
    .cmd_ready, .cmd, .cmd_en, .addr, .wr_data_rdy, .wr_data, .wr_data_en, .wr_data_end, .wr_data_mask,
    .rd_data, .rd_data_valid, .rd_data_end(), .sr_req(1'b0), .ref_req(1'b0), .sr_ack(), .ref_ack(), .burst(1'b0),
    .O_ddr_addr(ddr_addr), .O_ddr_ba(ddr_bank), .O_ddr_cs_n(ddr_cs), .O_ddr_ras_n(ddr_ras), .O_ddr_cas_n(ddr_cas),
    .O_ddr_we_n(ddr_we), .O_ddr_clk(ddr_ck), .O_ddr_clk_n(ddr_ck_n), .O_ddr_cke(ddr_cke), .O_ddr_odt(ddr_odt),
    .O_ddr_reset_n(ddr_reset_n), .O_ddr_dqm(ddr_dm), .IO_ddr_dq(ddr_dq), .IO_ddr_dqs(ddr_dqs), .IO_ddr_dqs_n(ddr_dqs_n));
endmodule
