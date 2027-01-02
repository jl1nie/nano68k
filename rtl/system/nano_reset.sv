// Resets: asserted at once by loss of lock or by a one-clock request on cpu_clk,
// released on each clock. The request needs cpu_clk derived from mem_clk.
module nano_reset(
  input logic cpu_clk, mem_clk, pix_clk, cpu_lock, vid_lock, request,
  output logic cpu_reset, mem_reset, pix_reset
);
  logic [3:0] cpu_rst = 0, mem_rst = 0, pix_rst = 0; logic [1:0] pix_req = 0; logic hold = 0;
  assign cpu_reset = !cpu_rst[3], mem_reset = !mem_rst[3], pix_reset = !pix_rst[3];
  always_ff @(posedge cpu_clk) hold <= request || (hold && !cpu_rst[1]);   // long enough for pix_clk
  always_ff @(posedge cpu_clk or negedge cpu_lock)
    if (!cpu_lock) cpu_rst <= 0; else if (request) cpu_rst <= 0; else cpu_rst <= {cpu_rst[2:0], 1'b1};
  always_ff @(posedge mem_clk or negedge cpu_lock)
    if (!cpu_lock) mem_rst <= 0; else if (request) mem_rst <= 0; else mem_rst <= {mem_rst[2:0], 1'b1};
  always_ff @(posedge pix_clk) pix_req <= {pix_req[0], hold};
  always_ff @(posedge pix_clk or negedge vid_lock)
    if (!vid_lock) pix_rst <= 0; else if (pix_req[1]) pix_rst <= 0; else pix_rst <= {pix_rst[2:0], 1'b1};
endmodule
