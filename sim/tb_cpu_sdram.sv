// Bus model of the TG68K physical side against the bridge, controller and device.
`timescale 1ns/1ps
module tb_cpu_sdram;
  parameter int CLK_KHZ = 64800;
  localparam real HALF = 500000.0/CLK_KHZ;
  logic clk=0, cpu_clk=0; int ph=0;
  always #(HALF) begin clk=~clk; if (clk) begin if (ph==0) cpu_clk=1; if (ph==2) cpu_clk=0; ph=(ph+1)%4; end end
  logic reset=1, cpu_reset=1; wire ready;
  logic [1:0] state=1; logic sel=0; logic [22:1] addr=0; logic uds_n=1, lds_n=1; logic [15:0] wdata=0;
  wire [31:0] rword; wire [15:0] rdata = addr[1] ? rword[15:0] : rword[31:16]; wire done;
  wire c_req,c_we,c_gnt,c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata,c_rdata;
  logic v_req=0; logic [20:0] v_addr=0; logic [3:0] v_len=1; logic [5:0] v_step=1; wire v_gnt,v_rvalid; wire [31:0] v_rdata;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o,dq_oe;
  cpu_sdram dut(.mem_clk(clk),.mem_reset(reset),.*);
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) ctl(.b_req(1'b0),.b_we(1'b0),.b_addr(21'd0),.b_len(4'd0),.b_be0(4'd0),.b_be1(4'd0),.b_wdata(32'd0),.b_gnt(),.b_wtake(),.b_rvalid(),.b_rdata(),
    .*);
  sdram_board #(.CLK_KHZ(CLK_KHZ)) board(.*);
  logic [15:0] ref_mem [0:4095];           // 8 KiB window straddling several rows
  localparam logic [22:1] BASE = 22'h1ff800;
  int seed=3, n, best_r=99, best_w=99, best_h=99, worst=0; bit video_on=0;
  logic [15:0] now_d; time changed=0;
  // done and rdata may change only at a CPU clock edge.
  always @(done or rword) if (ready && $time>changed && !$isunknown(done)) begin
    changed=$time; if (cpu_clk!==1 || $realtime-edge_at>0.01) $fatal(1,"done or data moved inside a CPU cycle");
  end
  realtime edge_at=0; always @(posedge cpu_clk) edge_at=$realtime;
  task access(input logic [1:0] st, input int i, input logic u, l, input logic [15:0] d);
    // Control settles within the first memory clock, write data by half a CPU cycle.
    {state,sel,addr,uds_n,lds_n} <= #(1.8*HALF) {st,1'b1,22'(BASE+i),u,l};
    wdata <= #2 'x; wdata <= #(3.8*HALF) d;
    n=0;
    do begin @(posedge cpu_clk); n++; if (n>60) $fatal(1,"no acknowledge"); end while (!done);
    if (n>worst) worst=n;
    if (st==3) begin if (!u) ref_mem[i][15:8]=d[15:8]; if (!l) ref_mem[i][7:0]=d[7:0]; if (n<best_w) best_w=n; end
    else begin
      if (rdata!==ref_mem[i]) $fatal(1,"read %0d is %h, want %h",i,rdata,ref_mem[i]);
      if (n<best_r) best_r=n;
    end
  endtask
  task idle(input int k); state <= #2 1; sel <= #2 $urandom(seed); addr <= #2 $urandom(seed); uds_n <= #2 1; lds_n <= #2 1; wdata <= #2 0; repeat(k) @(posedge cpu_clk); endtask
  initial forever begin
    @(posedge clk);
    if (video_on && ready) begin
      #1 v_req=1; v_addr=$urandom; v_len=1+$urandom%8;
      do @(negedge clk); while (!v_gnt); @(posedge clk); #1 v_req=0;
      repeat($urandom%30) @(posedge clk);
    end
  end
  int i, r;
  initial begin
    repeat(5) @(posedge clk); #1 reset=0; wait(ready); @(posedge cpu_clk) #1 cpu_reset=0; idle(3);
    for (i=0;i<4096;i++) access(3,i,0,0,$urandom);
    for (i=0;i<64;i++) begin access(2,2*i,0,0,0); idle(1); end
    if (best_r!=3 || best_w!=2) $fatal(1,"best read %0d, write %0d cycles",best_r,best_w);
    access(2,0,0,0,0); access(0,1,0,0,0);
    // Every lane pattern.
    for (i=0;i<16;i++) begin access(2,i,0,0,0); access(3,i,i[2],i[3],$urandom); access(2,i,0,0,0); access(2,i^1,0,0,0); end
    video_on=1; worst=0;
    for (int k=0;k<12000;k++) begin
      r=$urandom(seed); i=$urandom(seed)%(k%3==0?4096:8);
      access(r[0]?2'd3:(r[1]?2'd2:2'd0),i,r[0]&&r[2],r[0]&&r[3],$urandom);
      if (r[6:4]==0) idle(1+$urandom(seed)%4);
    end
    $display("PASS CPU bridge %0d kHz: read 3, write 2 cycles; worst %0d with video",CLK_KHZ,worst);
    $finish;
  end
  initial begin #60_000_000 $fatal(1,"timeout"); end
endmodule
