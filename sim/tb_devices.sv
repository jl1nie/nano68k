`timescale 1ns/1ps
// Timer and serial port against docs/system/nano.md, without a CPU.
module tb_devices;
  logic clk=0, reset=1; always #5 clk=~clk;
  logic t_go=0, u_go=0, we=0; logic [3:1] a=0; logic [15:0] d=0; wire [15:0] tq, uq; wire t_irq, u_irq;
  logic rxd=1; wire txd; wire loop_rx = rxd;
  timer #(.HZ(32'h0135_F1B4)) tim(.clk, .reset, .go(t_go), .we, .a, .d, .q(tq), .irq(t_irq));
  uart #(.DIVISOR(141)) ser(.clk, .reset, .go(u_go), .we, .a, .d, .q(uq), .irq(u_irq), .rxd(loop_rx), .txd,
    .lk_on(1'b0), .lk_put(1'b0), .lk_req(1'b0), .lk_put_data(8'd0), .lk_data(8'd0),
    .lk_rx(), .lk_lost(), .lk_sent(), .lk_fifo(), .lk_busy(), .lk_reset(), .lk_rx_data(), .lk_fifo_data());
  longint cyc=0; always @(posedge clk) cyc++;
  task access(input bit uart, w, input [3:0] off, input [15:0] data, output [15:0] got);
    @(negedge clk); we=w; a=off[3:1]; d=data; t_go=!uart; u_go=uart; #1 got=uart?uq:tq;
    @(negedge clk); t_go=0; u_go=0; we=0;
  endtask
  logic [15:0] r, h;
  task tw(input [3:0] o, input [15:0] v); access(0,1,o,v,r); endtask
  task tr(input [3:0] o); access(0,0,o,0,r); endtask
  task uw(input [3:0] o, input [15:0] v); access(1,1,o,v,r); endtask
  task ur(input [3:0] o); access(1,0,o,0,r); endtask
  task want(input [15:0] got, exp, input string what); if (got!==exp) $fatal(1,"%s: %h, want %h",what,got,exp); endtask

  // One frame with the given bit time in ns; stop is the stop bit's level.
  task send(input [7:0] b, input real t, input bit stop);
    rxd=0; #t; for (int i=0;i<8;i++) begin rxd=b[i]; #t; end rxd=stop; #t; rxd=1;
  endtask
  logic [7:0] sent[$], line;
  always @(negedge txd) if (!reset) begin       // receiver with its own idea of the bit time
    #(1410*1.5); for (int i=0;i<8;i++) begin line[i]=txd; #1410; end
    if (!txd) $fatal(1,"no stop bit");
    sent.push_back(line);
  end
  longint first, t0, t1; real t; logic [7:0] seed;
  initial begin
    repeat(4) @(negedge clk); reset=0;
    // ---- timer
    tr(4); want(r,16'h0135,"clock high"); tr(6); want(r,16'hF1B4,"clock low");
    tr(0); h=r; repeat(70000) @(negedge clk); tr(2); t0={h,r}; tr(0); h=r; tr(2); t1={h,r};
    if (t1-t0<70000 || t1-t0>70010) $fatal(1,"count latch %0d",t1-t0);
    repeat(2000) @(negedge clk); tr(12); want(r,0,"tick without a period");
    tw(8,0); tw(10,997); first=cyc;              // counts from the write of the low half
    tr(8); want(r,0,"period high"); tr(10); want(r,997,"period low");
    if (t_irq) $fatal(1,"early");
    wait(tim.pending); if (t_irq) $fatal(1,"interrupt while disabled");
    tw(14,1); tr(14); want(r,1,"enable"); if (!t_irq) $fatal(1,"no interrupt");
    tw(12,1); if (t_irq) $fatal(1,"not cleared");
    for (int i=2;i<=1000;i++) begin
      @(posedge t_irq); if (i==1000) t1=cyc;
      repeat($urandom%900) @(negedge clk);
      if (!t_irq) $fatal(1,"request dropped"); tw(12,1);
    end
    if (t1-first!=1000*997 && t1-first!=1000*997+1) $fatal(1,"1000 ticks took %0d",t1-first);
    tr(12); want(r,0,"missed too early");
    repeat(2500) @(negedge clk); tr(12); want(r,3,"missed tick");
    tw(12,2); tr(12); want(r[1],0,"missed not cleared"); want(r[0],1,"pending lost");
    // A clear that meets a new tick must not lose it.
    tw(12,3);
    for (int i=0;i<40;i++) begin
      wait(tim.left==32'(8-i%8)); tw(12,1); repeat(20) @(negedge clk);
      if (!t_irq) $fatal(1,"tick lost beside a clear, %0d",i);
    end
    tw(8,0); tw(10,0); tw(12,3); repeat(3000) @(negedge clk); tr(12); want(r,0,"stopped timer ticks");
    tw(10,50); repeat(60) @(negedge clk); @(negedge clk) reset=1; @(negedge clk) reset=0;
    tr(14); want(r,0,"enable after reset"); tr(10); want(r,0,"period after reset"); if (t_irq) $fatal(1,"irq after reset");
    $display("PASS timer");
    // ---- serial port
    ur(6); want(r,141,"divisor"); ur(2); want(r,16'h6,"idle status"); ur(0); want(r,0,"empty read"); ur(2); want(r,6,"after empty read");
    // Receive at 2% fast and slow, back to back, while the driver polls.
    for (int k=0;k<2;k++) begin
      t = k ? 1410*1.02 : 1410*0.98; seed = k?8'h5b:8'ha1;
      fork
        for (int i=0;i<100;i++) send(8'(seed+i*37),t,1);
        for (int i=0;i<100;i++) begin
          do begin ur(2); repeat($urandom%3000) @(negedge clk); end while (!r[0]);
          want(r&16'h18,0,"receive error"); ur(0); want(r,8'(seed+i*37),"received byte");
        end
      join
    end
    if (u_irq) $fatal(1,"interrupt while disabled");
    uw(4,1); send(8'h41,1410,1); repeat(20) @(negedge clk); if (!u_irq) $fatal(1,"no receive interrupt");
    ur(0); want(r,8'h41,"byte"); if (u_irq) $fatal(1,"receive interrupt stays");
    for (int i=0;i<18;i++) send(8'(i),1410,1);
    repeat(20) @(negedge clk); ur(2); want(r&16'h19,16'h9,"overrun");
    for (int i=0;i<16;i++) begin ur(0); want(r,i,"first 16 are kept"); end
    ur(2); want(r&1,0,"more than 16"); uw(2,16'h8); ur(2); want(r&8,0,"overrun not cleared");
    send(8'h33,1410,0); repeat(20) @(negedge clk); ur(2); want(r&16'h11,16'h11,"framing"); ur(0);
    uw(2,16'h10); ur(2); want(r&16'h11,0,"framing not cleared");
    rxd=0; #300 rxd=1; repeat(2000) @(negedge clk); ur(2); want(r&1,0,"glitch taken as a byte");
    // Send: 17 bytes fit while one is on the line, the next is dropped.
    uw(4,0); sent.delete(); uw(0,16'h100); repeat(400) @(negedge clk);
    for (int i=1;i<=16;i++) begin ur(2); want(r&2,2,"no room"); uw(0,i*7); end
    ur(2); want(r&6,0,"full"); uw(0,16'hEE);
    uw(4,2); if (u_irq) $fatal(1,"send interrupt when full");
    wait(u_irq); ur(2); if (sent.size()<7 || sent.size()>9) $fatal(1,"send interrupt after %0d",sent.size());
    do begin ur(2); repeat(50) @(negedge clk); end while (!r[2]);
    if (sent.size()!=17) $fatal(1,"%0d bytes sent",sent.size());
    for (int i=0;i<17;i++) want(sent[i],8'(i*7),"sent byte");
    uw(0,8'h55); repeat(300) @(negedge clk); reset=1; @(negedge clk); reset=0; #1 want(txd,1,"line after reset"); ur(4); want(r,0,"enable after reset");
    $display("PASS serial port"); $finish;
  end
  initial begin #200_000_000 $fatal(1,"timeout"); end
endmodule
