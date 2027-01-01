`timescale 1ns/1ps
module tb_sdram;
  parameter int CLK_KHZ = 64800;
  localparam real HALF = 500000.0/CLK_KHZ;
  logic clk=0; always #(HALF) clk=~clk;
  logic reset=1; wire ready;
  logic c_req=0, c_we=0; logic [20:0] c_addr=0; logic [3:0] c_be=0; logic [31:0] c_wdata=0;
  wire c_gnt, c_rvalid; wire [31:0] c_rdata;
  logic v_req=0; logic [20:0] v_addr=0; logic [3:0] v_len=0; logic [5:0] v_step=1; wire v_gnt, v_rvalid; wire [31:0] v_rdata;
  wire cke, cs_n, ras_n, cas_n, we_n; wire [31:0] dq_oe; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a;
  wire [31:0] dq_o, dq_i;
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) dut(.*);
  sdram_board #(.CLK_KHZ(CLK_KHZ)) board(.*);

  logic [31:0] shadow [0:2097151];
  logic [31:0] cq [0:15], vq [0:63]; int ch=0, ct=0, vh=0, vt=0;   // expected data, in grant order
  int now=0, creq_at, crd_at, worst_wait=0, worst_read=0, reads=0, bursts=0, seed=11;
  int since_v=0, since_c=0; bit idle_probe=0;
  always @(posedge clk) begin
    now++;
    if (!reset) begin
      if ((c_gnt || v_gnt) && !ready) $fatal(1,"grant before ready");
      if (c_gnt && v_gnt) $fatal(1,"two grants");
      if (c_req && c_gnt) begin
        if (c_we) begin for (int i=0;i<4;i++) if (c_be[i]) shadow[c_addr][8*i+:8]=c_wdata[8*i+:8]; end
        else begin cq[ct%16]=shadow[c_addr]; ct++; crd_at=now; end
        if (now-creq_at>worst_wait) worst_wait=now-creq_at;
        since_c=0; if (v_req) begin since_v++; if (since_v>1) $fatal(1,"video starved"); end
      end
      if (v_req && v_gnt) begin
        for (int i=0;i<v_len;i++) begin vq[vt%64]=shadow[21'(v_addr+i*v_step)]; vt++; end
        since_v=0; if (c_req) begin since_c++; if (since_c>1) $fatal(1,"CPU starved"); end
        bursts++;
      end
      if (c_rvalid) begin
        if (ch==ct) $fatal(1,"unexpected CPU data");
        if (c_rdata!==cq[ch%16]) $fatal(1,"CPU read %h, want %h",c_rdata,cq[ch%16]);
        ch++; reads++; if (now-crd_at>worst_read) worst_read=now-crd_at;
      end
      if (v_rvalid) begin
        if (vh==vt) $fatal(1,"unexpected video data");
        if (v_rdata!==vq[vh%64]) $fatal(1,"video word %0d is %h, want %h",vh,v_rdata,vq[vh%64]);
        vh++;
      end
    end
  end
  // Masters change their outputs just after the clock edge.
  task cpu(input logic we, input logic [20:0] ad, input logic [3:0] be, input logic [31:0] d);
    #1; c_req=1; c_we=we; c_addr=ad; c_be=be; c_wdata=d; creq_at=now;
    do @(negedge clk); while (!c_gnt); @(posedge clk); #1; c_req=0;
    c_addr=$urandom; c_wdata=$urandom; c_be=$urandom;
    if (!we) begin while (ch!=ct) @(posedge clk); end else @(posedge clk);
  endtask
  task video(input logic [20:0] ad, input logic [3:0] n, input logic [5:0] s=1);
    #1; v_req=1; v_addr=ad; v_len=n; v_step=s;
    do @(negedge clk); while (!v_gnt); @(posedge clk); #1; v_req=0; v_addr=$urandom; v_len=$urandom; v_step=$urandom;
    while (vh!=vt) @(posedge clk);
  endtask
  function automatic logic [20:0] near(input int k);   // clusters around row, bank and memory ends
    near = {k[4:0],8'd0,8'd0} + 21'($urandom(seed)%24) - 21'd12;
  endfunction
  task fill; // every location the random phase can touch: 7 steps of 48 words from near a cluster
    for (int k=0;k<32;k++) for (int i=0;i<380;i++) cpu(1,{k[4:0],16'd0}+21'(i)-21'd20,15,$urandom);
  endtask
  function automatic logic [5:0] some_step(input int r);   // landscape and both portrait pitches
    some_step = r%3==0 ? 6'd1 : r%3==1 ? 6'd24 : 6'd48;
  endfunction
  int read_ns, wait_ns;
  initial begin
    repeat(5) @(posedge clk); reset=0;
    wait(ready);
    // Address lines: one location per address bit, all written before any is read.
    cpu(1,0,15,32'hffffffff);
    for (int i=0;i<21;i++) cpu(1,21'd1<<i,15,32'h1000000+i);
    cpu(0,0,15,0); for (int i=0;i<21;i++) cpu(0,21'd1<<i,15,0);
    // Byte lanes, including no lane at all.
    for (int b=0;b<16;b++) begin cpu(1,100+b,15,32'h11223344); cpu(1,100+b,b[3:0],32'haabbccdd); cpu(0,100+b,15,0); end
    read_ns=worst_read*2*HALF;
    if (read_ns>200) $fatal(1,"uncontended read %0d ns",read_ns);
    fill;
    for (int n=1;n<=8;n++) for (int k=0;k<20;k++) video(21'(-14+k),n[3:0]);
    for (int k=0;k<20;k++) video(21'h10000-12+k,8);
    // Bursts with a step over row, bank and memory ends: every start around each of them.
    for (int s=24;s<=48;s+=24) for (int k=0;k<s+12;k+=1) begin
      video(21'(-(7*s)+k*7),8,6'(s));                       // memory end
      video(21'(-14+k),8,6'(s));                            // row and bank ends near 0
      video(21'h10000+21'(20-(7*s)+k*7),8,6'(s));           // up to a bank boundary inside memory
    end
    // Both ports saturated with random traffic.
    worst_wait=0;
    fork
      for (int i=0;i<6000;i++) begin cpu($urandom(seed)%2,near($urandom(seed)%32),$urandom(seed),$urandom); if (i%8==0) repeat($urandom(seed)%6) @(posedge clk); end
      for (int j=0;j<4500;j++) begin video(near($urandom(seed)%32),1+$urandom(seed)%8,some_step($urandom(seed)%1000)); if (j%8==0) repeat($urandom(seed)%6) @(posedge clk); end
    join
    wait_ns=worst_wait*2*HALF;
    if (wait_ns>600) $fatal(1,"CPU waited %0d ns",wait_ns);
    // Idle: refresh continues and data survives.
    repeat(3000) @(posedge clk); for (int k=0;k<32;k++) cpu(0,near(k),15,0);
    // Reset in the middle of traffic.
    fork begin video(21'hfc,8); cpu(1,5,15,1); end join_none
    while (v_rvalid!==1) @(posedge clk);
    #1 reset=1; disable fork; c_req=0; v_req=0; ch=0; ct=0; vh=0; vt=0; since_c=0; since_v=0;
    repeat(5) @(posedge clk); if (ready!==0) $fatal(1,"ready in reset");
    board.ram.power_up; #1 reset=0; wait(ready);
    fill; for (int k=0;k<32;k++) begin cpu(0,near(k),15,0); video(near(k),8,some_step(k)); end
    $display("PASS SDRAM %0d kHz: read %0d ns, worst CPU wait %0d ns, refresh gap %0d ns, %0d reads, %0d bursts",
             CLK_KHZ,read_ns,wait_ns,board.ram.max_gap_ns,reads,bursts);
    $finish;
  end
  initial begin #40_000_000 $fatal(1,"timeout"); end
endmodule
