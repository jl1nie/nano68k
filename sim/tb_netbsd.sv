// NetBSD on the simulated system. The card image comes from os/netbsd/nano68k/make-card.py.
// +card=IMAGE +script=FILE [+out=IMAGE] [+limit=MS]
// [+fb=FILE: the one-bit picture at the end, PBM] [+times=FILE: the console with the simulated time of each line]
// A picture is 1280x720, taken from memory. In portrait (docs/video/portrait.md) it is 720x1280 and upright, made
// from the pixels the circuit sends.
// The script holds lines "expect TEXT", "send TEXT" (a carriage return is
// added), "mark" and "elapsed MIN MAX" (simulated ms since mark),
// "reject" and "status" (the next written block fails), "pause MS", "key HH" (one byte, hex) and
// "shot NAME" (the picture now, as PGM in the +fb file name with .NAME added). The console goes to standard output.
`timescale 1ns/1ps
module tb_netbsd;
  parameter int CLK_KHZ = 64800, SECTORS = 16384;
  logic mem_clk=0, cpu_clk=0, pix_clk=0;
  always #(2000000.0/CLK_KHZ) cpu_clk=~cpu_clk;
  // Both run only for the resets, around a change of the display's control register, and while a portrait picture
  // is taken; see fast_memory.sv. Without them the display stays off.
  logic video=0; int settle=0;
  initial begin repeat(200) #7 mem_clk=~mem_clk; forever begin wait(video || settle!=0); #7 mem_clk=~mem_clk; end end
  initial begin
    repeat(200) #6.734 pix_clk=~pix_clk;
    forever begin wait(video || settle!=0); #6.734 pix_clk=~pix_clk; if (settle!=0) settle--; end
  end
  logic locked=0, uart_rx=1; wire cpu_reset, mem_reset, pix_reset, reset_request, uart_tx;
  nano_reset resets(.*,.cpu_lock(locked),.vid_lock(locked),.request(reset_request));
  wire [7:0] progress, gray; wire underrun, halted, de, hsync, vsync;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o,dq_oe;
  nano_system #(.BLIT(0), .CLK_KHZ(CLK_KHZ)) dut(.short_run(1'b1),.key_mode(1'b0),.key_depth2(1'b0),.*);
  wire sd_clk, sd_mosi, sd_cs_n, sd_miso;
  sd_card #(.SECTORS(SECTORS)) card(.sck(sd_clk),.mosi(sd_mosi),.cs_n(sd_cs_n),.miso(sd_miso));
  assign dq_i=0;

  localparam real BIT=1.0e9/115200; string seen="", image, script, line, arg; logic [7:0] c, c1;
  int f, n, lo, hi, limit=60000, times=0; bit first=1; realtime from=0;
  always @(negedge uart_tx) if (locked && !cpu_reset) begin
    #(BIT*1.5); for (int i=0;i<8;i++) begin c[i]=uart_tx; #BIT; end
    if (!uart_tx) $fatal(1,"serial framing");
    $write("%c",c); $fflush();
    if (times!=0) begin
      if (first) $fwrite(times,"%0.3f ",$realtime/1e9);
      first=c==8'h0a; $fwrite(times,"%c",c); if (first) $fflush(times);
    end seen={seen,string'(c)};
  end
  task key(input [7:0] b);
    uart_rx=0; #BIT; for (int i=0;i<8;i++) begin uart_rx=b[i]; #BIT; end uart_rx=1; #BIT;
  endtask
  // Position after the first occurrence of what in seen, or -1.
  function automatic int found(string what);
    for (int i=0;i+what.len()<=seen.len();i++) if (seen.substr(i,i+what.len()-1)==what) return i+what.len();
    return -1;
  endfunction
  // The circuit has to see the display go off, or it would go on with strips of the old depth and direction.
  always @(dut.vctl) settle=1000;
  wire portrait = dut.vctl[4] ^ dut.vctl[3];
  // The third frame from here as the circuit sends it, turned back: upright[v*720+u]. The memory is copied first, so
  // the picture is that of one moment; if the program changed the start or the mode meanwhile, take it again.
  byte unsigned upright [0:720*1280-1];
  task turned;
    logic [4:0] mode; logic [15:0] start; int x, y, n; logic was;
    do begin
      mode=dut.vctl; start=dut.base;
      for (int i=0;i<2097152;i++) dut.sdram.mem[i]=dut.bridge.mem[i];
      video=1; was=1; n=0;
      while (n<3) begin @(negedge pix_clk); if (vsync && !was) n++; was=vsync; end
      n=0;
      while (n<1280*720) begin
        @(negedge pix_clk);
        if (de) begin
          x=n%1280; y=n/1280; n++;
          if (mode[3]) upright[x*720+719-y]=gray; else upright[(1279-x)*720+y]=gray;
        end
      end
      video=0;
    end while (dut.vctl!==mode || dut.base!==start);
    if (underrun) $fatal(1,"display underrun");
  endtask
  task shot(input string name);
    int g, p, two; logic [31:0] w; two=int'(dut.vctl[2]);
    if (dut.vctl[1:0]!==2'b01) $fatal(1,"display mode %b",dut.vctl);
    if (portrait) begin
      turned(); g=$fopen(name,"wb"); $fwrite(g,"P5\n720 1280\n255\n");
      for (int i=0;i<720*1280;i++) $fwrite(g,"%c",upright[i]);
      $fclose(g); return;
    end
    g=$fopen(name,"wb"); $fwrite(g,"P5\n1280 720\n255\n");
    for (int i=0;i<(28800<<two);i++) begin
      w=dut.bridge.mem[21'({dut.base,5'b0}+i)];
      for (int k=0;k<(32>>two);k++) begin
        p = two!=0 ? 85*int'(w[31:30]) : 255*int'(w[31]); w = two!=0 ? w<<2 : w<<1; $fwrite(g,"%c",p[7:0]);
      end
    end
    $fclose(g);
  endtask
  always @(progress) $display("[%0.3f ms progress %h]",$realtime/1e6,progress);
  initial begin
    if (!$value$plusargs("card=%s",image)) $fatal(1,"no card");
    void'($value$plusargs("limit=%d",limit));
    if ($value$plusargs("times=%s",line)) times=$fopen(line,"w");
    void'($value$plusargs("crc=%d",card.bad_crc)); void'($value$plusargs("token=%d",card.bad_token));
    void'($value$plusargs("tokens=%d",card.bad_tokens));
    void'($value$plusargs("silent=%d",card.silent));
    #1; for (int i=0;i<2097152;i++) dut.bridge.mem[i]=$urandom;
    f=$fopen(image,"rb"); n=$fread(card.mem,f); $fclose(f); if (n!=SECTORS*512) $fatal(1,"card image has %0d bytes",n);
    #100 locked=1;
    if ($value$plusargs("script=%s",script)) begin
      f=$fopen(script,"r"); if (f==0) $fatal(1,"no script");
      while ($fgets(line,f)>0) begin
        line=line.substr(0,line.len()-2);
        if (line.len()>7 && line.substr(0,6)=="expect ") begin
          arg=line.substr(7,line.len()-1); n=-1;
          while (found(arg)<0) begin n=seen.len(); while (seen.len()==n) #1_000_000; end
          n=found(arg); seen= n==seen.len() ? "" : seen.substr(n,seen.len()-1);
          $display("[%0.3f ms: got \"%s\"]",$realtime/1e6,arg); $fflush();
        end else if (line=="reject") card.reject=1;
        else if (line=="status") card.status=8'h04;
        else if ($sscanf(line,"pause %d",n)==1) repeat(n) #1_000_000;
        else if ($sscanf(line,"key %h",c1)==1) key(c1);
        else if (line.len()>5 && line.substr(0,4)=="shot ") begin
          void'($value$plusargs("fb=%s",image)); shot({image,".",line.substr(5,line.len()-1)});
          if (times!=0) begin $fwrite(times,"\n== shot %s\n",line.substr(5,line.len()-1)); first=1; end
        end
        else if (line=="mark") from=$realtime;
        else if ($sscanf(line,"elapsed %d %d",lo,hi)==2) begin
          n=int'(($realtime-from)/1e6); $display("[%0d ms since mark]",n);
          if (n<lo || n>hi) begin $display("\nFAIL took %0d ms, want %0d to %0d",n,lo,hi); $finish; end
        end else if (line.len()>=5 && line.substr(0,4)=="send ") begin
          #5_000_000; for (int i=5;i<line.len();i++) key(line[i]); key(8'h0d);
        end
      end
      $fclose(f);
      if ($value$plusargs("out=%s",image)) begin
        f=$fopen(image,"wb"); for (int i=0;i<SECTORS*512;i++) $fwrite(f,"%c",card.mem[i]); $fclose(f);
      end
      if ($value$plusargs("fb=%s",image)) begin
        if (dut.vctl[2:0]!==3'b001) $fatal(1,"display mode %b",dut.vctl);
        if (portrait) begin
          logic [7:0] b; turned(); f=$fopen(image,"wb"); $fwrite(f,"P4\n720 1280\n");
          for (int i=0;i<90*1280;i++) begin
            for (int k=0;k<8;k++) b[7-k]=!upright[i*8+k][7];      // 1 is black
            $fwrite(f,"%c",b);
          end
        end else begin
          f=$fopen(image,"wb"); $fwrite(f,"P4\n1280 720\n");
          for (int i=0;i<28800;i++) $fwrite(f,"%u",~{<<8{dut.bridge.mem[21'({dut.base,5'b0}+i)]}});
        end
        $fclose(f);
      end
      $display("\nPASS NetBSD at %0d kHz, %0d blocks written, %0.1f simulated seconds",CLK_KHZ/4,card.writes,$realtime/1e9); $finish;
    end
  end
  // Reading dut.pa in a timed process would make Verilator evaluate the CPU twice.
  logic [31:0] where; always @(posedge cpu_clk) where<=dut.pa;
  // +profile=FILE: every 100 ms the last fetch address, then the most used 16-byte blocks since.
  string profile=""; int hist [0:65535], pf, most, at, other=0; logic [31:0] fetch;
  always @(posedge cpu_clk) if (profile!="") begin
    if (dut.state==0) fetch<=dut.pa;
    if (fetch<32'h100000) hist[fetch[19:4]]++; else other++;
  end
  initial if ($value$plusargs("profile=%s",profile)) begin
    pf=$fopen(profile,"w");
    forever begin
      #100_000_000; $fwrite(pf,"%0d ms fetch %h user %0d%%:",$realtime/1e6,fetch,other/(CLK_KHZ/4));
      for (int k=0;k<8;k++) begin
        most=0; for (int i=0;i<65536;i++) if (hist[i]>most) begin most=hist[i]; at=i; end
        $fwrite(pf," %h=%0d",20'(at*16),most); hist[at]=0;
      end
      $fwrite(pf,"\n"); $fflush(pf); other=0; for (int i=0;i<65536;i++) hist[i]=0;
    end
  end
  always @(posedge cpu_clk) if (halted) $fatal(1,"CPU halted, address %h",dut.pa);
  initial begin #1; repeat(limit) #1_000_000; $display("\nFAIL timeout after %0d ms, address %h",limit,where); $finish; end
endmodule
