// TG68K, MMU, SDRAM, boot ROM, provisional registers and scanout. Board clocks,
// SDRAM pins and HDMI stay in the board top. Contract: docs/memory/cpu-bus.md
module nano_system #(parameter int CLK_KHZ = 64800, parameter bit CACHE = 1) (
  input logic cpu_clk, mem_clk, pix_clk, cpu_reset, mem_reset, pix_reset,
  input logic key_mode, key_depth2, short_run,
  output logic [7:0] progress, output logic underrun,
  output logic cke, cs_n, ras_n, cas_n, we_n, output logic [3:0] dqm, output logic [1:0] ba,
  output logic [10:0] a, input logic [31:0] dq_i, output logic [31:0] dq_o, dq_oe,
  output logic de, hsync, vsync, output logic [7:0] gray
);
  // ---- CPU ----
  wire [31:0] pa; wire [15:0] wdata, ram_q; wire [1:0] state; wire uds_n, lds_n;
  wire ram_done, drained; logic local_done, from_rom;
  wire [15:0] rom_q; logic [15:0] reg_q;
  wire [15:0] rdata = ram_done ? ram_q : from_rom ? rom_q : reg_q;
  TG68KdotC_Kernel cpu(
    .clk(cpu_clk), .nReset(!cpu_reset), .clkena_in(state == 2'b01 || ram_done || local_done),
    .data_in(rdata), .IPL(3'b111), .IPL_autovector(1'b1), .berr(1'b0),
    .CPU(2'b11), .CPU030(1'b1), .EC030(1'b0), .s21_en(1'b0), .long_ack(1'b0), .data_in_hi(16'b0),
    .addr_out(pa), .data_write(wdata), .busstate(state), .nWr(), .nUDS(uds_n), .nLDS(lds_n));

  // ---- decode ----
  logic overlay;                           // reads at 0 come from ROM after reset
  // Register and ROM accesses wait for the buffered memory write.
  wire access = state != 2'b01, write = state == 2'b11;
  wire low = pa[31:24] == 0;
  wire top = low && &pa[23:20];
  wire ram = low && !pa[23] && !(overlay && !write);
  wire regs = top && pa[19:12] == 8'h80;
  wire local_go = access && !ram && !local_done && drained;
  wire rom = (low && !pa[23]) || (top && pa[19:12] == 0);
  logic [31:0] cycles; logic [15:0] low_q;
  logic [2:0] video; logic [15:0] base;
  logic [1:0] mode_s, depth_s, under_s;
  boot_rom boot(.clk(cpu_clk), .a(pa[10:1]), .q(rom_q));
  always_ff @(posedge cpu_clk) begin
    cycles <= cycles + 1'b1;
    mode_s <= {mode_s[0], key_mode}; depth_s <= {depth_s[0], key_depth2}; under_s <= {under_s[0], underrun};
    local_done <= local_go;
    from_rom <= rom;
    reg_q <= 0;
    if (local_go) begin
      if (top) overlay <= 0;
      if (regs && write) case (pa[3:1])
        0: video <= wdata[2:0];
        1: base <= wdata;
        3: progress <= wdata[7:0];
        default: ;
      endcase
      if (regs && !write) case (pa[3:1])
        2: reg_q <= {short_run, 12'b0, depth_s[1], mode_s[1], under_s[1]};
        4: begin reg_q <= cycles[31:16]; low_q <= cycles[15:0]; end
        5: reg_q <= low_q;
        default: ;
      endcase
    end
    if (cpu_reset) begin
      overlay <= 1; local_done <= 0; video <= 0; base <= 0; progress <= 0; cycles <= 0;
    end
  end

  // ---- memory and display ----
  wire c_req, c_we, c_gnt, c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata, c_rdata;
  wire v_req, v_gnt, v_rvalid; wire [20:0] v_addr; wire [3:0] v_len; wire [31:0] v_rdata;
  wire [1:0] m_state; wire [22:1] m_addr; wire m_uds_n, m_lds_n, m_done; wire [15:0] m_wdata; wire [31:0] m_word;
  cpu_cache #(.ENABLE(CACHE)) cache(.clk(cpu_clk), .reset(cpu_reset), .state, .sel(ram), .addr(pa[22:1]),
    .uds_n, .lds_n, .wdata, .rdata(ram_q), .ack(ram_done), .drained,
    .m_state, .m_addr, .m_uds_n, .m_lds_n, .m_wdata, .m_done, .m_word);
  cpu_sdram bridge(.cpu_clk, .mem_clk, .cpu_reset, .mem_reset, .state(m_state), .sel(1'b1), .addr(m_addr),
    .uds_n(m_uds_n), .lds_n(m_lds_n), .wdata(m_wdata), .rword(m_word), .done(m_done),
    .c_req, .c_we, .c_addr, .c_be, .c_wdata, .c_gnt, .c_rvalid, .c_rdata);
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) sdram(.clk(mem_clk), .reset(mem_reset), .ready(),
    .c_req, .c_we, .c_addr, .c_be, .c_wdata, .c_gnt, .c_rvalid, .c_rdata,
    .v_req, .v_addr, .v_len, .v_gnt, .v_rvalid, .v_rdata,
    .cke, .cs_n, .ras_n, .cas_n, .we_n, .dqm, .ba, .a, .dq_i, .dq_o, .dq_oe);
  scanout scan(.pix_clk, .pix_reset, .mem_clk, .mem_reset, .enable(video[0]), .mode(video[1]),
    .depth2(video[2]), .base({base, 5'b0}), .palette(32'hff_aa_55_00), .underrun,
    .req(v_req), .gnt(v_gnt), .addr(v_addr), .len(v_len), .rvalid(v_rvalid), .rdata(v_rdata),
    .de, .hsync, .vsync, .gray);
endmodule
