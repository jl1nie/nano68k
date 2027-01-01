// Random CPU traffic through the cache, bus bridge, controller and SDRAM model.
`timescale 1ns/1ps
module tb_cpu_cache;
  parameter bit ENABLE = 1;
  localparam int CLK_KHZ = 64800; localparam real HALF = 500000.0/CLK_KHZ;
  logic mem_clk=0, clk=0; int ph=0;
  always #(HALF) begin mem_clk=~mem_clk; if (mem_clk) begin if (ph==0) clk=1; if (ph==2) clk=0; ph=(ph+1)%4; end end
  logic reset=1; wire ready;
  logic [1:0] state=1; logic sel=0; logic [22:1] addr=0; logic uds_n=1, lds_n=1; logic [15:0] wdata=0;
  wire [15:0] rdata; wire ack, drained;
  wire [1:0] m_state; wire [22:1] m_addr; wire m_uds_n, m_lds_n, m_done; wire [15:0] m_wdata; wire [31:0] m_word;
  wire c_req,c_we,c_gnt,c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata,c_rdata;
  logic v_req=0; logic [20:0] v_addr=0; logic [3:0] v_len=8; logic [5:0] v_step=1; wire v_gnt,v_rvalid; wire [31:0] v_rdata;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o,dq_oe;
  logic purge=0; wire purging;
  cpu_cache #(.ENABLE(ENABLE)) dut(.*);
  cpu_sdram bridge(.cpu_clk(clk),.mem_clk,.cpu_reset(reset),.mem_reset(reset),.state(m_state),.sel(1'b1),
    .addr(m_addr),.uds_n(m_uds_n),.lds_n(m_lds_n),.wdata(m_wdata),.rword(m_word),.done(m_done),
    .c_req,.c_we,.c_addr,.c_be,.c_wdata,.c_gnt,.c_rvalid,.c_rdata);
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) ctl(.clk(mem_clk),
    .b_req(1'b0),.b_we(1'b0),.b_addr(21'd0),.b_len(4'd0),.b_be0(4'd0),.b_be1(4'd0),.b_wdata(32'd0),.b_gnt(),.b_wtake(),.b_rvalid(),.b_rdata(),.*);
  sdram_fast ram(.clk(mem_clk),.*);
  // 8 lines in each of 5 pages that share an index, plus a 16 KiB range.
  logic [15:0] want [0:65535]; int seed=7, n, reads=0, writes=0, first_hits=0;
  function automatic int pick(input int k);
    pick = k%4==0 ? $urandom(seed)%8192 : 2048*($urandom(seed)%5) + $urandom(seed)%16;
  endfunction
  task go(input logic w, input int i, input logic u, l, input logic [15:0] d, input int gap);
    if (gap>0) begin
      state <= #2 1; sel <= #2 1; addr <= #2 $urandom(seed); repeat(gap-1) @(posedge clk);
      addr <= #2 i; @(posedge clk);
    end
    state <= #2 w ? 2'd3 : 2'd2*($urandom(seed)%2); sel <= #2 1; addr <= #2 i; uds_n <= #2 u; lds_n <= #2 l;
    wdata <= #2 'x; wdata <= #(5*HALF) d;
    n=0; do begin @(negedge clk); #(3*HALF); n++; if (n>200) $fatal(1,"no acknowledge at %0d",i); 
      if (ack && !w && rdata!==want[i]) $fatal(1,"read %h is %h, want %h",i*2,rdata,want[i]);
      if (!ack) @(posedge clk); end while (!ack);
    @(posedge clk);
    if (w) begin if (!u) want[i][15:8]=d[15:8]; if (!l) want[i][7:0]=d[7:0]; writes++; end
    else begin reads++; if (n==1) first_hits++; end
  endtask
  task expect_n(input int cycles, input string what); if (n!=cycles) $fatal(1,"%s took %0d cycles",what,n+1); endtask
  initial forever begin @(posedge mem_clk); if (ready && reads>200) begin
    #1 v_req=1; v_addr=$urandom; do @(negedge mem_clk); while (!v_gnt); @(posedge mem_clk); #1 v_req=0; repeat($urandom%40) @(posedge mem_clk); end end
  int i, h; logic [31:0] whole;
  initial begin
    for (int k=0;k<2097152;k++) ram.mem[k]=$urandom;
    for (int k=0;k<65536;k++) want[k]= k%2 ? ram.mem[k/2][15:0] : ram.mem[k/2][31:16];
    repeat(5) @(posedge mem_clk); #1 reset=0; wait(ready); @(posedge clk);
    // Cycle counts include the idle cycle that presents the address.
    go(0,0,0,0,0,4); go(0,100,0,0,0,9); expect_n(4,"read miss");
    go(0,101,0,0,0,1); if (ENABLE) expect_n(1,"read hit");
    go(1,100,0,1,16'h5aa5,9); expect_n(1,"write"); go(0,100,0,0,0,1); if (ENABLE) expect_n(1,"read passing a write");
    for (int k=0;k<30000;k++) begin
      i=pick(k); h=$urandom(seed);
      go(h[0]&&h[1],i,h[2]&&h[3],h[4]&&h[5],h[31:16],h[8:7]==0?0:h[8:7]);
    end
    // Memory itself must agree once the buffer has drained.
    state <= #2 1; do @(posedge clk); while (!drained); repeat(2) @(posedge clk);
    for (int k=0;k<65536;k++) begin whole=ram.mem[k/2]; if ((k%2 ? whole[15:0] : whole[31:16])!==want[k]) $fatal(1,"memory %h",k*2); end
    $display("PASS cache enable=%0d: %0d reads, %0d hits, %0d writes",ENABLE,reads,first_hits,writes); $finish;
  end
  initial #80_000_000 $fatal(1,"timeout");
endmodule
