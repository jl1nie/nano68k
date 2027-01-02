// The 138K's memory port (CPU clock) to the user side of the Gowin DDR3 controller (clk_out). Contract: docs/memory/ddr3.md
// Three Gray-coded pointers and the `lost` bit cross, each through two registers; data waits in distributed RAM until its pointer shows it.
// Constraints for the crossings: boards/console138k/ddrtest.sdc.
module ddr3_bridge #(
  parameter int CALIB_WAIT = 5_000_000          // clocks of dclk that calibration must hold: 50 ms
) (
  // CPU side, in clk
  input  logic         clk, m_reset,
  input  logic         rst_n,                    // asynchronous: power-on reset and the PLLs' lock
  output logic         calibrated,
  output logic         lost,                     // calibration went away later; stays until rst_n. Nothing is reset
  input  logic         m_valid, m_write,
  output logic         m_ready, m_rvalid,
  input  logic [26:5]  m_addr,
  input  logic [255:0] m_wdata,
  input  logic [31:0]  m_be,                     // 1: written
  output logic [255:0] m_rdata,
  // the controller's user side, in dclk
  input  logic         dclk, init_calib_complete,
  input  logic         cmd_ready, wr_data_rdy, rd_data_valid,
  input  logic [255:0] rd_data,
  output logic         cmd_en, wr_data_en, wr_data_end,
  output logic [2:0]   cmd,
  output logic [28:0]  addr,                     // rank, bank, row, column
  output logic [255:0] wr_data,
  output logic [31:0]  wr_data_mask              // 1: not written
);
  function automatic logic [2:0] gray3(input logic [2:0] b); return b ^ (b >> 1); endfunction
  function automatic logic [3:0] gray4(input logic [3:0] b); return b ^ (b >> 1); endfunction

  // ---- calibration, in dclk: up once it has held CALIB_WAIT clocks without a break, and then it stays.
  // Two short counters with a registered carry: one of 23 bits was the slowest path of clk_out in the whole system.
  // The wait is rounded up to a multiple of 2^LOW clocks.
  localparam int LOW = ($clog2(CALIB_WAIT + 1) + 1) / 2;
  localparam int BLOCKS = (CALIB_WAIT + 2**LOW - 1) >> LOW;
  logic [LOW-1:0] low; logic [$clog2(BLOCKS+1)-1:0] blocks; logic carry, up, gone;
  always_ff @(posedge dclk or negedge rst_n)
    if (!rst_n) begin low <= '0; blocks <= '0; carry <= 0; up <= 0; gone <= 0; end
    else begin
      if (!init_calib_complete) begin low <= '0; blocks <= '0; carry <= 0; end
      else begin
        low <= low + 1'b1;
        carry <= low == '1;
        if (carry && !up) blocks <= blocks + 1'b1;
        if (32'(blocks) == BLOCKS) up <= 1;
      end
      if (up && !init_calib_complete) gone <= 1;
    end

  // ---- reset of both sides: power-on or a PLL's lock lost. Asserted at once, released in each clock.
  logic [1:0] c_sync, d_sync, gone_c;
  wire link_n = rst_n && up;
  always_ff @(posedge clk or negedge link_n)
    if (!link_n) c_sync <= 0; else c_sync <= {c_sync[0], 1'b1};
  always_ff @(posedge dclk or negedge link_n)
    if (!link_n) d_sync <= 0; else d_sync <= {d_sync[0], 1'b1};
  wire c_rst_n = c_sync[1], d_rst_n = d_sync[1];
  assign calibrated = c_rst_n;
  always_ff @(posedge clk or negedge c_rst_n)
    if (!c_rst_n) gone_c <= 0; else gone_c <= {gone_c[0], gone};
  assign lost = gone_c[1];

  // ---- queues: 4 requests, 8 answers
  logic [310:0] requests [4] /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [255:0] answers [8]  /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [2:0] req_wbin, req_wgray, req_rbin, req_rgray;     // written in clk, dclk
  logic [3:0] ans_wbin, ans_wgray, ans_rbin;                // written in dclk, dclk, clk
  logic [2:0] req_wgray_d1, req_wgray_d2;                   // in dclk
  logic [2:0] req_rgray_c1, req_rgray_c2;                   // in clk
  logic [3:0] ans_wgray_c1, ans_wgray_c2;                   // in clk

  // ---- CPU side
  logic [3:0] reads;                              // asked and not yet out of the answer queue: at most 8
  logic drop;                                     // since a system reset, until all from before it is done
  wire full = req_wgray == (req_rgray_c2 ^ 3'b110);
  wire all_sent = req_wgray == req_rgray_c2;
  assign m_ready = c_rst_n && !m_reset && !drop && !full && (m_write || reads != 4'd8);
  wire take = m_valid && m_ready;
  wire answer = gray4(ans_rbin) != ans_wgray_c2;  // taken at once
  assign m_rvalid = answer && !m_reset && !drop;
  assign m_rdata = answers[ans_rbin[2:0]];

  always_ff @(posedge clk) if (take) requests[req_wbin[1:0]] <= {m_write, m_addr, m_be, m_wdata};
  always_ff @(posedge clk or negedge c_rst_n)
    if (!c_rst_n) begin
      req_wbin <= 0; req_wgray <= 0; req_rgray_c1 <= 0; req_rgray_c2 <= 0; ans_wgray_c1 <= 0; ans_wgray_c2 <= 0;
      ans_rbin <= 0; reads <= 0; drop <= 0;
    end else begin
      req_rgray_c1 <= req_rgray; req_rgray_c2 <= req_rgray_c1;
      ans_wgray_c1 <= ans_wgray; ans_wgray_c2 <= ans_wgray_c1;
      if (take) begin req_wbin <= req_wbin + 3'd1; req_wgray <= gray3(req_wbin + 3'd1); end
      if (answer) ans_rbin <= ans_rbin + 4'd1;
      reads <= reads + 4'(take && !m_write) - 4'(answer);
      if (m_reset) drop <= 1; else if (all_sent && reads == 0) drop <= 0;
    end

  // ---- controller side. A request leaves the queue in the clock in which the controller takes it. cmd_en is one clock
  // long, only when the controller can take the whole request, and never in two clocks in a row.
  logic sent;
  wire h_write; wire [26:5] h_addr; wire [31:0] h_be; wire [255:0] h_data;
  assign {h_write, h_addr, h_be, h_data} = requests[req_rbin[1:0]];
  assign cmd_en = d_rst_n && !sent && req_rgray != req_wgray_d2 && cmd_ready && (!h_write || wr_data_rdy);
  assign cmd = h_write ? 3'b000 : 3'b001;
  // bank from line bits 9:7, so neighbouring pages of 4 KiB are in different banks
  assign addr = {1'b0, h_addr[14:12], 3'b000, h_addr[26:15], h_addr[11:5], 3'b000};
  assign wr_data = h_data;
  assign wr_data_mask = ~h_be;
  assign wr_data_en = cmd_en && h_write;
  assign wr_data_end = wr_data_en;

  always_ff @(posedge dclk) if (rd_data_valid) answers[ans_wbin[2:0]] <= rd_data;
  always_ff @(posedge dclk or negedge d_rst_n)
    if (!d_rst_n) begin
      sent <= 0; req_wgray_d1 <= 0; req_wgray_d2 <= 0; req_rbin <= 0; req_rgray <= 0; ans_wbin <= 0; ans_wgray <= 0;
    end else begin
      sent <= cmd_en;
      req_wgray_d1 <= req_wgray; req_wgray_d2 <= req_wgray_d1;
      if (cmd_en) begin req_rbin <= req_rbin + 3'd1; req_rgray <= gray3(req_rbin + 3'd1); end
      if (rd_data_valid) begin ans_wbin <= ans_wbin + 4'd1; ans_wgray <= gray4(ans_wbin + 4'd1); end
    end
endmodule
