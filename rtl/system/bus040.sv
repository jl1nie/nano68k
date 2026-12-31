// AP68040 bus to second-level cache, devices and one DMA master. Contract: docs/system/bus040.md
module bus040 #(
  parameter logic [31:0] RAM_BYTES = 32'h0800_0000, ROM_BYTES = 32'h0001_0000,
  // Framebuffer: FB_BYTES a power of two and FB_BASE a multiple of it, 0 for none. It is also seen at FB_WINDOW.
  parameter logic [31:0] FB_BYTES = 32'h0008_0000, FB_BASE = RAM_BYTES - FB_BYTES, FB_WINDOW = 32'hFF80_0000,
  parameter logic [31:0] DEV_BASE = 32'hFF00_0000, DEV_LAST = 32'hFFFF_FFFF
) (
  input  logic        clk, rst_n, overlay,
  // CPU
  input  logic [31:0] a, d_o,
  input  logic [1:0]  siz, tt,
  input  logic [2:0]  tm,
  input  logic        rw_n, ts_n, lock_n,
  output logic [31:0] d_i,
  output logic        ta_n, tea_n, tci_n, tbi_n, avec_n,
  // DMA, the protocol of the L2 port
  input  logic        dma_valid, dma_write, dma_burst,
  output logic        dma_ready, dma_ack,
  input  logic [26:2] dma_addr,
  input  logic [31:0] dma_wdata,
  input  logic [3:0]  dma_be,
  // devices
  output logic        dev_valid, dev_write, dev_rom,
  output logic [31:0] dev_addr, dev_wdata,
  output logic [3:0]  dev_be,
  input  logic        dev_ack, dev_err,
  input  logic [31:0] dev_rdata,
  // L2
  output logic        l2_valid, l2_write, l2_burst, l2_bypass,
  input  logic        l2_ready, l2_ack,
  output logic [26:2] l2_addr,
  output logic [31:0] l2_wdata,
  output logic [3:0]  l2_be,
  input  logic [31:0] l2_rdata                      // also the DMA master's read data
);
  // The CPU holds address, attributes and data until TA or TEA.
  wire start = !ts_n && rst_n;
  wire ack_cycle = tt == 2'd3;
  wire refused = tt == 2'd2 || (ack_cycle && tm == 0);
  wire rom = overlay && rw_n && a < ROM_BYTES;
  wire ram = a < RAM_BYTES;
  wire window = a >= FB_WINDOW && a - FB_WINDOW < FB_BYTES;              // inside the device range
  wire dev = rom || (!window && a >= DEV_BASE && a <= DEV_LAST);
  wire to_l2 = !ack_cycle && !refused && !rom && (ram || window);
  wire [26:2] cpu_addr = window ? FB_BASE[26:2] | (a[26:2] & 25'((FB_BYTES - 1) >> 2)) : a[26:2];
  wire to_dev = !ack_cycle && !refused && dev;
  wire [3:0] lanes = siz == 2'd1 ? 4'b1000 >> a[1:0] : siz == 2'd2 ? (a[1] ? 4'b0011 : 4'b1100) : 4'hF;

  // ---- sharing the L2 port
  logic held, owner_dma, last_dma;                  // a CPU request that waits; whose acks these are; who came last
  wire cpu_wants = (start && to_l2) || held;
  wire dma_wants = dma_valid && lock_n;
  wire pick_dma = dma_wants && (!cpu_wants || !last_dma);
  assign l2_valid = cpu_wants || dma_wants;
  assign l2_write = pick_dma ? dma_write : !rw_n;
  assign l2_burst = pick_dma ? dma_burst : siz == 2'd3;
  assign l2_addr = pick_dma ? dma_addr : cpu_addr;
  assign l2_bypass = {5'd0, l2_addr, 2'd0} >= FB_BASE && {5'd0, l2_addr, 2'd0} - FB_BASE < FB_BYTES;
  assign l2_be = pick_dma ? dma_be : lanes;
  assign l2_wdata = owner_dma ? dma_wdata : d_o;    // taken with ack, after the request
  assign dma_ready = l2_ready && pick_dma;
  assign dma_ack = l2_ack && owner_dma;
  always_ff @(posedge clk)
    if (!rst_n) begin held <= 0; owner_dma <= 0; last_dma <= 0; end
    else begin
      held <= cpu_wants && !(l2_ready && !pick_dma);
      if (l2_valid && l2_ready) begin owner_dma <= pick_dma; last_dma <= pick_dma; end
    end

  // ---- everything else is answered from registers
  logic answer, fail, inhibit, vector; logic [31:0] data;
  assign dev_write = !rw_n;
  assign dev_rom = rom;
  assign dev_addr = a;
  assign dev_wdata = d_o;
  assign dev_be = lanes;
  always_ff @(posedge clk) begin
    answer <= 0; fail <= 0; inhibit <= 0; vector <= 0;
    if (dev_ack) data <= dev_rdata;
    if (!rst_n) dev_valid <= 0;
    else if (dev_valid) begin
      if (dev_ack || dev_err) begin dev_valid <= 0; answer <= !dev_err; fail <= dev_err; inhibit <= 1; end
    end else if (start) begin
      if (to_dev) dev_valid <= 1;
      else if (ack_cycle && !refused) begin answer <= 1; vector <= 1; end
      else if (!to_l2) fail <= 1;
    end
  end
  assign ta_n = !(answer || (l2_ack && !owner_dma));
  assign tea_n = !fail;
  assign tci_n = !inhibit;
  assign tbi_n = !inhibit;
  assign avec_n = !vector;
  assign d_i = answer ? data : l2_rdata;
endmodule
