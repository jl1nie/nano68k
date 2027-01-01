`timescale 1ns/1ps
module tb_sdram;
  parameter int CLK_KHZ = 64800;
  localparam real HALF = 500000.0/CLK_KHZ;
  logic clk=0; always #(HALF) clk=~clk;
  logic reset=1; wire ready;
  logic c_req=0, c_we=0; logic [20:0] c_addr=0; logic [3:0] c_be=0; logic [31:0] c_wdata=0;
  wire c_gnt, c_rvalid; wire [31:0] c_rdata;
  logic v_req=0; logic [20:0] v_addr=0; logic [3:0] v_len=0; logic [5:0] v_step=1; wire v_gnt, v_rvalid; wire [31:0] v_rdata;
  // The burst port: 1 to 9 words, read or write, inside the top 64K words.
  logic b_req=0, b_we=0; logic [20:0] b_addr=0; logic [3:0] b_len=0, b_be0=0, b_be1=0; wire b_gnt, b_wtake, b_rvalid;
  wire [31:0] b_rdata; logic [31:0] b_data [0:8]; int b_at=0;
  logic [31:0] b_wdata=0;                  // a register, as in the BitBLT circuit
  wire cke, cs_n, ras_n, cas_n, we_n; wire [31:0] dq_oe; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a;
  wire [31:0] dq_o, dq_i;
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) dut(.*);
  sdram_board #(.CLK_KHZ(CLK_KHZ)) board(.*);

  logic [31:0] shadow [0:2097151];
  logic [31:0] cq [0:15], vq [0:63], bq [0:63]; int ch=0, ct=0, vh=0, vt=0, bh=0, bt=0;   // expected data, in grant order
  int now=0, creq_at, crd_at, worst_wait=0, worst_read=0, reads=0, bursts=0, seed=11;
  int behind [0:8];                        // [3*i+j]: grants to port j while port i waits
  int b_bursts=0, b_writes=0;
  function automatic void granted(input int j);
    logic [2:0] waiting; waiting = {b_req, v_req, c_req};
    for (int i=0;i<3;i++) if (i!=j && waiting[i]) begin
      if (behind[3*i+j]!=0) $fatal(1,"port %0d starved by port %0d",i,j);
      behind[3*i+j]=1;
    end
    for (int i=0;i<3;i++) behind[3*j+i]=0;
  endfunction
  function automatic logic [20:0] in_area(input logic [20:0] ad, input int i);
    in_area = 21'h1F0000 | {5'b0, 16'(ad + i)};
  endfunction
  always @(posedge clk) begin
    now++;
    if (!reset) begin
      if ((c_gnt || v_gnt || b_gnt) && !ready) $fatal(1,"grant before ready");
      if (c_gnt + v_gnt + b_gnt > 1) $fatal(1,"two grants");
      if (c_req && c_gnt) begin
        if (c_we) begin for (int i=0;i<4;i++) if (c_be[i]) shadow[c_addr][8*i+:8]=c_wdata[8*i+:8]; end
        else begin cq[ct%16]=shadow[c_addr]; ct++; crd_at=now; end
        if (now-creq_at>worst_wait) worst_wait=now-creq_at;
        granted(0);
      end
      if (v_req && v_gnt) begin
        for (int i=0;i<v_len;i++) begin vq[vt%64]=shadow[21'(v_addr+i*v_step)]; vt++; end
        granted(1);
        bursts++;
      end
      if (b_req && b_gnt) begin
        b_at <= 0;
        for (int i=0;i<b_len;i++) begin
          logic [20:0] at; at=in_area(b_addr,i);
          if (b_we) begin
            logic [3:0] be; be = (i==0 ? b_be0 : 4'hf) & (i==b_len-1 ? b_be1 : 4'hf);
            for (int k=0;k<4;k++) if (be[k]) shadow[at][8*k+:8]=b_data[i][8*k+:8];
          end else begin bq[bt%64]=shadow[at]; bt++; end
        end
        granted(2); b_bursts++; b_writes+=int'(b_we);
      end
      if (b_wtake) begin b_at <= b_at + 1; b_wdata <= b_data[b_at+1]; end
      if (b_rvalid) begin
        if (bh==bt) $fatal(1,"unexpected burst data");
        if (b_rdata!==bq[bh%64]) $fatal(1,"burst word %0d is %h, want %h",bh,b_rdata,bq[bh%64]);
        bh++;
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
  task blit(input logic we, input logic [20:0] ad, input logic [3:0] n, input logic [3:0] be0, be1);
    for (int i=0;i<n;i++) b_data[i]=$urandom;
    #1; b_req=1; b_we=we; b_addr=in_area(ad,0); b_len=n; b_be0=be0; b_be1=be1; b_wdata=b_data[0];
    do @(negedge clk); while (!b_gnt); @(posedge clk); #1; b_req=0;
    b_addr=$urandom; b_len=$urandom; b_we=$urandom; b_be0=$urandom; b_be1=$urandom;
    // The data stays until the last word has been taken.
    if (we) begin while (b_at!=n) @(posedge clk); end else begin while (bh!=bt) @(posedge clk); end
  endtask
  function automatic logic [20:0] near(input int k);   // clusters around row, bank and memory ends
    near = {k[4:0],8'd0,8'd0} + 21'($urandom(seed)%24) - 21'd12;
  endfunction
  task fill; // every location the random phase can touch: 7 steps of 48 words from near a cluster
    for (int k=0;k<32;k++) for (int i=0;i<380;i++) cpu(1,{k[4:0],16'd0}+21'(i)-21'd20,15,$urandom);
    for (int i=-40;i<600;i++) cpu(1,in_area(21'(i),0),15,$urandom);
  endtask
  function automatic logic [5:0] some_step(input int r);   // landscape and both portrait pitches
    some_step = r%3==0 ? 6'd1 : r%3==1 ? 6'd24 : 6'd48;
  endfunction
  int read_ns, wait_ns, burst_ns;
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
    // Burst port alone: every length, over row ends and over the end of its area, which is the end of memory.
    for (int n=1;n<=9;n++) for (int k=0;k<12;k++) begin
      logic [20:0] ad; ad = k<6 ? 21'(-k-2) : 21'(256-k+4);
      blit(1,ad,n[3:0],4'($urandom),4'($urandom)); blit(0,ad,n[3:0],15,15);
      blit(1,ad+21'd2,n[3:0],15,15); blit(0,ad,4'd9,15,15);
    end
    for (int k=0;k<16;k++) begin cpu(0,21'(k),15,0); cpu(0,21'h1F0000-21'(k)-21'd1,15,0); end   // untouched outside
    // All three ports saturated.
    worst_wait=0;
    fork
      for (int i=0;i<4000;i++) begin cpu($urandom(seed)%2,near($urandom(seed)%32),$urandom(seed),$urandom); if (i%8==0) repeat($urandom(seed)%6) @(posedge clk); end
      for (int j=0;j<2500;j++) begin video(near($urandom(seed)%32),1+$urandom(seed)%8,some_step($urandom(seed)%1000)); if (j%8==0) repeat($urandom(seed)%6) @(posedge clk); end
      for (int m=0;m<4000;m++) begin
        blit($urandom(seed)%2, $urandom(seed)%4==0 ? 21'(-($urandom(seed)%9)-1) : 21'($urandom(seed)%540),
             $urandom(seed)%3==0 ? 1+$urandom(seed)%9 : 9, $urandom(seed), $urandom(seed));
        if (m%8==0) repeat($urandom(seed)%6) @(posedge clk);
      end
    join
    burst_ns=worst_wait*2*HALF;
    if (burst_ns>800) $fatal(1,"CPU waited %0d ns with the burst port busy",burst_ns);
    // Idle: refresh continues and data survives.
    repeat(3000) @(posedge clk); for (int k=0;k<32;k++) cpu(0,near(k),15,0);
    // Reset in the middle of traffic.
    fork begin video(21'hfc,8); cpu(1,5,15,1); end join_none
    while (v_rvalid!==1) @(posedge clk);
    #1 reset=1; disable fork; c_req=0; v_req=0; ch=0; ct=0; vh=0; vt=0; bh=0; bt=0; for (int i=0;i<9;i++) behind[i]=0;
    repeat(5) @(posedge clk); if (ready!==0) $fatal(1,"ready in reset");
    board.ram.power_up; #1 reset=0; wait(ready);
    fill; for (int k=0;k<32;k++) begin cpu(0,near(k),15,0); video(near(k),8,some_step(k)); end
    $display("PASS SDRAM %0d kHz: read %0d ns, worst CPU wait %0d ns, with the burst port %0d ns, refresh gap %0d ns, %0d reads, %0d bursts, %0d on the burst port (%0d writes)",
             CLK_KHZ,read_ns,wait_ns,burst_ns,board.ram.max_gap_ns,reads,bursts,b_bursts,b_writes);
    $finish;
  end
  initial begin #80_000_000 $fatal(1,"timeout"); end
endmodule
