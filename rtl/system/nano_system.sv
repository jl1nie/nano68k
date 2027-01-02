// TG68K, MMU, SDRAM, boot ROM, registers and scanout. Board clocks, SDRAM pins and
// HDMI stay in the board top. Contract: docs/system/nano.md, bus in docs/memory/cpu-bus.md
module nano_system #(parameter int CLK_KHZ = 64800, parameter bit CACHE = 1, parameter bit BLIT = 1) (
  input logic cpu_clk, mem_clk, pix_clk, cpu_reset, mem_reset, pix_reset,
  input logic key_mode, key_depth2, short_run,
  output logic [7:0] progress, output logic underrun, halted, reset_request,
  input logic uart_rx, output logic uart_tx,
  output logic sd_clk, sd_mosi, sd_cs_n, input logic sd_miso,
  output logic cke, cs_n, ras_n, cas_n, we_n, output logic [3:0] dqm, output logic [1:0] ba,
  output logic [10:0] a, input logic [31:0] dq_i, output logic [31:0] dq_o, dq_oe,
  output logic de, hsync, vsync, output logic [7:0] gray
);
  // ---- CPU ----
  wire [31:0] pa; wire [15:0] wdata, ram_q; wire [1:0] state; wire uds_n, lds_n;
  wire ram_done, drained; logic local_done, from_rom, from_card, bus_error;
  wire [15:0] rom_q, card_q; logic [15:0] reg_q;
  wire [15:0] rdata = ram_done ? ram_q : from_rom ? rom_q : from_card ? card_q : reg_q;
  wire n_reset_out, timer_irq, serial_irq, input_irq, card_irq; logic device_reset;
  // Level 6 serial, 5 timer, 4 keyboard and mouse, 2 card. Registered here, so that the CPU sees one level per clock.
  logic [2:0] ipl;
  always_ff @(posedge cpu_clk) ipl <= device_reset ? 3'd7 : serial_irq ? ~3'd6 : timer_irq ? ~3'd5 : input_irq ? ~3'd4 : card_irq ? ~3'd2 : 3'd7;
  always_ff @(posedge cpu_clk) device_reset <= cpu_reset || !n_reset_out;   // RESET instruction
  TG68KdotC_Kernel cpu(
    .clk(cpu_clk), .nReset(!cpu_reset), .clkena_in(state == 2'b01 || ram_done || local_done),
    .data_in(rdata), .IPL(ipl), .IPL_autovector(1'b1), .berr(bus_error && local_done), .halted, .nResetOut(n_reset_out),
    .CPU(2'b11), .CPU030(1'b1), .EC030(1'b0), .s21_en(1'b0), .long_ack(1'b0), .data_in_hi(16'b0),
    .addr_out(pa), .data_write(wdata), .busstate(state), .nWr(), .nUDS(uds_n), .nLDS(lds_n));

  // ---- decode ----
  logic overlay;                           // reads at 0 come from ROM after reset
  // Register and ROM accesses wait for the buffered memory write.
  wire access = state != 2'b01, write = state == 2'b11;
  wire low = pa[31:23] == 0;
  wire ram = (low && !(overlay && !write)) || pa[31:23] == 9'h088;    // 44000000: RAM again
  wire regs = pa[31:19] == 13'h0800 && pa[15:12] == 0;                 // blocks at 4000x000
  wire sys = regs && pa[18:16] == 0, timer = regs && pa[18:16] == 1, serial = regs && pa[18:16] == 2, card = regs && pa[18:16] == 3,
       video = regs && pa[18:16] == 4, hid = regs && pa[18:16] == 5;
  wire top = pa[31:24] == 8'h41;
  wire local_go = access && !ram && !local_done && drained;
  wire rom = low || (top && pa[23:13] == 0);
  localparam logic [31:0] HZ = CLK_KHZ * 250;   // CPU clock is a quarter of the memory clock
  wire word_go = local_go && !(write && (uds_n || lds_n)), device_go = word_go && pa[11:4] == 0;
  wire [15:0] timer_q, serial_q, card_reg_q;
  timer #(.HZ(HZ)) tick(.clk(cpu_clk), .reset(device_reset), .go(device_go && timer), .we(write),
    .a(pa[3:1]), .d(wdata), .q(timer_q), .irq(timer_irq));
  wire lk_on, lk_rx, lk_put, lk_lost, lk_req, lk_sent, lk_fifo, lk_busy, lk_reset;
  wire [7:0] lk_rx_data, lk_put_data, lk_data, lk_fifo_data;
  uart #(.DIVISOR(16'((HZ + 57600) / 115200))) port(.clk(cpu_clk), .reset(device_reset),
    .go(device_go && serial), .we(write), .a(pa[3:1]), .d(wdata), .q(serial_q), .irq(serial_irq),
    .rxd(uart_rx), .txd(uart_tx), .lk_on, .lk_put, .lk_req, .lk_put_data, .lk_data,
    .lk_rx, .lk_lost, .lk_sent, .lk_fifo, .lk_busy, .lk_reset, .lk_rx_data, .lk_fifo_data);
  // ---- the PC line, and keyboard and mouse from it: docs/host/README.md. A register is two words, high half first.
  wire attached, kbd_report, mouse_report; wire [7:0] kbd_modifiers, mouse_btn, mouse_wheel;
  wire [47:0] kbd_keys; wire [11:0] mouse_dx, mouse_dy; wire [31:0] hid_q;
  host_link #(.CLOCK_HZ(HZ), .MACHINE(8'd2)) link(.clk(cpu_clk), .lk_on, .lk_rx, .lk_rx_data, .lk_put, .lk_put_data, .lk_lost,
    .lk_req, .lk_data, .lk_sent, .lk_fifo, .lk_fifo_data, .lk_busy, .lk_reset, .attached,
    .kbd_report, .kbd_modifiers, .kbd_keys, .mouse_report, .mouse_btn, .mouse_dx, .mouse_dy, .mouse_wheel);
  input138 #(.CLOCK_HZ(HZ), .SOCKETS(1), .ID(32'h4E32_4849), .BLOCK(1)) input_queue(.clk(cpu_clk), .rst_n(1'b1),
    .dev_reset(device_reset), .sel(word_go && hid && write && pa[1]), .we(1'b1), .addr(pa[11:0]), .be(4'hF),
    .wdata({16'd0, wdata}), .ack(), .err(), .rdata(), .irq(input_irq), .value(hid_q), .attached, .usb_clk(cpu_clk),
    .kbd_report, .kbd_modifiers, .kbd_keys, .mouse_report, .mouse_btn, .mouse_dx, .mouse_dy, .mouse_wheel);
  sd_spi storage(.clk(cpu_clk), .reset(device_reset), .go(device_go && card),
    .buf_go(word_go && card && pa[11:9] == 1), .we(write), .a(pa[8:1]), .d(wdata), .q(card_reg_q),
    .buf_q(card_q), .irq(card_irq), .sck(sd_clk), .mosi(sd_mosi), .cs_n(sd_cs_n), .miso(sd_miso));
  logic [4:0] vctl; logic [15:0] base;        // vctl: on, mode, depth2, turn (2 bits)
  // BitBLT, video registers 40 to 5E: docs/video/blit20.md
  localparam logic [22:0] FB_BASE = 23'h7C0000; localparam int FB_BYTES = 'h40000;
  wire blit_at = video && pa[11:5] == 7'h02;
  wire blit_wr = local_go && blit_at && write && !uds_n && !lds_n;
  wire [15:0] blit_q; wire blit_busy, purge, purging;
  logic [1:0] mode_s, depth_s, under_s;
  boot_rom boot(.clk(cpu_clk), .a(pa[12:1]), .q(rom_q));
  always_ff @(posedge cpu_clk) begin
    reset_request <= 0;
    mode_s <= {mode_s[0], key_mode}; depth_s <= {depth_s[0], key_depth2}; under_s <= {under_s[0], underrun};
    local_done <= local_go;
    bus_error <= !(rom || sys || timer || serial || card || video || hid) || (regs && write && (uds_n || lds_n));
    from_rom <= rom; from_card <= card && pa[11:9] == 1;
    reg_q <= 0;
    if (local_go) begin
      if (top) overlay <= 0;
      // Registers take whole words only. ROM ignores writes.
      if (sys && write && !uds_n && !lds_n && pa[11:0] == 'h006) progress <= wdata[7:0];
      if (sys && write && !uds_n && !lds_n && pa[11:0] == 'h008) reset_request <= wdata == 16'h5253;
      if (video && write && !uds_n && !lds_n) case (pa[11:0])
        'h000: vctl <= wdata[4:0];
        'h002: base <= wdata;
        default: ;
      endcase
      if (!write) case (pa[11:0])
        'h000: if (sys) reg_q <= 16'h4e32;
        'h002: if (sys) reg_q <= 1;
        'h004: if (sys) reg_q <= {9'b0, serial_irq, timer_irq, input_irq, 1'b0, card_irq, 2'b0}; else if (video) reg_q <= {14'b0, 1'b1, under_s[1]};   // bit 1: can turn
        'h012: if (video) reg_q <= {12'b0, blit_busy, BLIT, 2'b0};    // STATUS, the low half of the long at 10
        'h006: if (sys) reg_q <= {8'b0, progress};
        'h00a: if (sys) reg_q <= 8;
        'h00c: if (sys) reg_q <= {short_run, 13'b0, depth_s[1], mode_s[1]};
        default: ;
      endcase
      if (blit_at && !write) reg_q <= blit_q;
      if (device_go && !write && timer) reg_q <= timer_q;
      if (device_go && !write && serial) reg_q <= serial_q;
      if (device_go && !write && card) reg_q <= card_reg_q;
      if (hid && !write && pa[11:5] == 0) reg_q <= pa[1] ? hid_q[15:0] : hid_q[31:16];
    end
    if (device_reset) begin vctl <= 0; base <= 0; end
    if (cpu_reset) begin overlay <= 1; local_done <= 0; progress <= 0; reset_request <= 0; end
  end

  // ---- memory and display ----
  wire c_req, c_we, c_gnt, c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata, c_rdata;
  wire v_req, v_gnt, v_rvalid; wire [20:0] v_addr; wire [3:0] v_len; wire [5:0] v_step; wire [31:0] v_rdata;
  wire [1:0] m_state; wire [22:1] m_addr; wire m_uds_n, m_lds_n, m_done; wire [15:0] m_wdata; wire [31:0] m_word;
  cpu_cache #(.ENABLE(CACHE), .FB_BASE(FB_BASE), .FB_BYTES(FB_BYTES)) cache(.clk(cpu_clk), .reset(cpu_reset), .purge, .purging, .state, .sel(ram), .addr(pa[22:1]),
    .uds_n, .lds_n, .wdata, .rdata(ram_q), .ack(ram_done), .drained,
    .m_state, .m_addr, .m_uds_n, .m_lds_n, .m_wdata, .m_done, .m_word);
  cpu_sdram bridge(.cpu_clk, .mem_clk, .cpu_reset, .mem_reset, .state(m_state), .sel(1'b1), .addr(m_addr),
    .uds_n(m_uds_n), .lds_n(m_lds_n), .wdata(m_wdata), .rword(m_word), .done(m_done),
    .c_req, .c_we, .c_addr, .c_be, .c_wdata, .c_gnt, .c_rvalid, .c_rdata);
  wire b_req, b_we, b_gnt, b_wtake, b_rvalid; wire [20:0] b_addr; wire [3:0] b_len, b_be0, b_be1; wire [31:0] b_wdata, b_rdata;
  blit20 #(.FB_BASE(FB_BASE), .FB_BYTES(FB_BYTES)) blit(.cpu_clk, .cpu_reset, .device_reset, .wr(blit_wr), .index(pa[4:1]),
    .wdata, .q(blit_q), .busy(blit_busy), .purge, .purging, .mem_clk, .mem_reset,
    .b_req, .b_we, .b_addr, .b_len, .b_be0, .b_be1, .b_wdata, .b_gnt, .b_wtake, .b_rvalid, .b_rdata);
  sdram_ctl #(.CLK_KHZ(CLK_KHZ), .B_BASE(FB_BASE[22:2]), .B_BITS($clog2(FB_BYTES) - 2)) sdram(.clk(mem_clk), .reset(mem_reset), .ready(),
    .c_req, .c_we, .c_addr, .c_be, .c_wdata, .c_gnt, .c_rvalid, .c_rdata,
    .v_req, .v_addr, .v_len, .v_step, .v_gnt, .v_rvalid, .v_rdata,
    .b_req, .b_we, .b_addr, .b_len, .b_be0, .b_be1, .b_wdata, .b_gnt, .b_wtake, .b_rvalid, .b_rdata,
    .cke, .cs_n, .ras_n, .cas_n, .we_n, .dqm, .ba, .a, .dq_i, .dq_o, .dq_oe);
  scanout scan(.pix_clk, .pix_reset, .mem_clk, .mem_reset, .enable(vctl[0]), .mode(vctl[1]),
    .depth2(vctl[2]), .turn(vctl[4:3]), .base({base, 5'b0}), .palette(32'hff_aa_55_00), .underrun, .base_taken(),
    .req(v_req), .gnt(v_gnt), .addr(v_addr), .len(v_len), .step(v_step), .rvalid(v_rvalid), .rdata(v_rdata),
    .de, .hsync, .vsync, .gray);
endmodule
