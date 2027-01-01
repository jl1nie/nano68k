// Stand-ins for cpu_sdram and sdram_ctl in long simulations (check-netbsd.sh): memory
// that answers after a fixed number of CPU clocks, without a memory clock. The real pair is
// covered by check-system.sh and check-sdram.sh. The video port answers from its own copy of the
// memory, which the bench fills to take a portrait picture; its clock runs only then.
`timescale 1ns/1ps
module cpu_sdram(
  input logic cpu_clk, mem_clk, cpu_reset, mem_reset,
  input logic [1:0] state, input logic sel, input logic [22:1] addr,
  input logic uds_n, lds_n, input logic [15:0] wdata,
  output logic [31:0] rword, output logic done,
  output logic c_req, c_we, output logic [20:0] c_addr, output logic [3:0] c_be,
  output logic [31:0] c_wdata, input logic c_gnt, c_rvalid, input logic [31:0] c_rdata
);
  parameter int READ = 3, WRITE = 2;       // CPU clocks to done, one more than the best case
  logic [31:0] mem [0:2097151]; logic [2:0] n=0;
  wire access = sel && state != 2'b01 && !done, write = state == 2'b11;
  always_ff @(posedge cpu_clk) begin
    done <= 0; n <= access ? n+1'b1 : 0;
    if (access && n+1 == (write ? WRITE : READ)) begin
      done <= 1; n <= 0; rword <= mem[addr[22:2]];
      if (write && !uds_n) mem[addr[22:2]][addr[1] ? 8 : 24 +: 8] <= wdata[15:8];
      if (write && !lds_n) mem[addr[22:2]][addr[1] ? 0 : 16 +: 8] <= wdata[7:0];
    end
    if (cpu_reset) begin done <= 0; n <= 0; end
  end
  assign c_req=0, c_we=0, c_addr=0, c_be=0, c_wdata=0;
endmodule
// No BitBLT here: its port is never granted. The bench sets BLIT=0, so STATUS says so and the CPU draws.
module sdram_ctl #(parameter int CLK_KHZ = 64800, parameter logic [20:0] B_BASE = 0, parameter int B_BITS = 16) (
  input logic clk, reset, output logic ready,
  input logic c_req, c_we, input logic [20:0] c_addr, input logic [3:0] c_be, input logic [31:0] c_wdata,
  output logic c_gnt, c_rvalid, output logic [31:0] c_rdata,
  input logic v_req, input logic [20:0] v_addr, input logic [3:0] v_len, input logic [5:0] v_step, output logic v_gnt, v_rvalid, output logic [31:0] v_rdata,
  input logic b_req, b_we, input logic [20:0] b_addr, input logic [3:0] b_len, b_be0, b_be1, input logic [31:0] b_wdata,
  output logic b_gnt, b_wtake, b_rvalid, output logic [31:0] b_rdata,
  output logic cke, cs_n, ras_n, cas_n, we_n, output logic [3:0] dqm, output logic [1:0] ba,
  output logic [10:0] a, input logic [31:0] dq_i, output logic [31:0] dq_o, dq_oe
);
  assign c_gnt=0, c_rvalid=0, b_gnt=0, b_wtake=0, b_rvalid=0;
  logic [31:0] mem [0:2097151]; logic [20:0] a_v; logic [3:0] left=0; logic [5:0] apart;
  initial begin v_gnt=0; v_rvalid=0; end
  always_ff @(posedge clk) begin
    v_gnt <= 0; v_rvalid <= 0;
    if (left!=0) begin v_rvalid<=1; v_rdata<=mem[a_v]; a_v<=a_v+21'(apart); left<=left-1'b1; end
    else if (v_req && !v_gnt) begin v_gnt<=1; a_v<=v_addr; apart<=v_step; left<=v_len; end
    if (reset) begin v_gnt<=0; v_rvalid<=0; left<=0; end
  end
endmodule
