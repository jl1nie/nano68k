// The boot program on the real CPU, MMU, bridge, controller and scanout, with the
// SDRAM model. Every displayed pixel is compared with the memory contents.
`timescale 1ns/1ps
module tb_system;
  parameter int CLK_KHZ = 64800;
  parameter bit CACHE = 1;
  logic mem_clk=0, cpu_clk=0, pix_clk=0; int ph=0;
  always #(500000.0/CLK_KHZ) begin
    mem_clk=~mem_clk;
    if (mem_clk) begin if (ph==0) cpu_clk=1; if (ph==2) cpu_clk=0; ph=(ph+1)%4; end
  end
  always #6.734 pix_clk=~pix_clk;
  logic locked=0, uart_rx=1; wire cpu_reset, mem_reset, pix_reset, reset_request, uart_tx;
  nano_reset resets(.*,.cpu_lock(locked),.vid_lock(locked),.request(reset_request));
  logic key_mode=1, key_depth2=1;
  wire [7:0] progress, gray; wire underrun, halted, de, hsync, vsync;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o,dq_oe;
  nano_system #(.CLK_KHZ(CLK_KHZ),.CACHE(CACHE)) dut(.short_run(1'b1),.*);
  sdram_fast ram(.clk(mem_clk),.*);

  localparam int FB = 'h100000/4;
  int x=0,y=0,good=0,px,py,pw,ph_; logic was_de=0, check=0, expect_fail=0;
  always @(negedge pix_clk) begin
    if (de) begin
      if (check) begin
        logic [7:0] want; int b, bits; logic [31:0] w; b=x-px; bits=key_depth2?2:1; want=0;
        if (b>=0 && b<pw && y>=py && y<py+ph_) begin
          w=ram.mem[FB+(y-py)*pw*bits/32+b*bits/32]; w=w<<((b*bits)%32);
          want=key_depth2 ? {4{w[31:30]}} : {8{w[31]}}; good++;
        end
        if (gray!==want) $fatal(1,"pixel %0d,%0d is %h, want %h",x,y,gray,want);
      end
      x++;
    end else if (was_de) begin x=0; y++; end
    if (vsync) begin x=0; y=0; end
    was_de=de;
  end
  // A register write may take effect only after every earlier memory write was granted.
  always @(posedge cpu_clk) if (!cpu_reset && dut.local_done && dut.m_state==2'b11) $fatal(1,"register access passed a memory write");
  always @(progress) begin
    $display("%0t ns: progress %h",$time/1000,progress);
    if (progress[6] && !expect_fail) $fatal(1,"program failed at step %0d pc-side address %h",progress[5:0],dut.pa);
  end
  // Terminal at a true 115200 baud.
  localparam real BIT=1.0e9/115200; string text=""; logic [7:0] line;
  always @(negedge uart_tx) if (locked && !cpu_reset) begin
    #(BIT*1.5); for (int i=0;i<8;i++) begin line[i]=uart_tx; #BIT; end
    if (!uart_tx) $fatal(1,"serial framing");
    text={text,string'(line)};
  end
  task key(input [7:0] b);
    uart_rx=0; #BIT; for (int i=0;i<8;i++) begin uart_rx=b[i]; #BIT; end uart_rx=1; #BIT;
  endtask
  always @(posedge cpu_clk) if (dut.device_reset) begin @(negedge cpu_clk); if (dut.vctl!=0) $fatal(1,"RESET left the display on"); end
  task size;
    px=key_mode?400:0; py=key_mode?124:0; pw=key_mode?1120:1280; ph_=key_mode?832:720;
  endtask
  // The picture the program should have drawn: bars, inverted from line 32.
  task picture;
    int words; logic [1:0] s;
    words=pw*(key_depth2?2:1)/32;
    for (int l=0;l<40;l++) for (int w=0;w<words;w++) begin
      s=w[4:3]^{2{l>=32}};
      if (ram.mem[FB+l*words+w]!=={16{s}}) $fatal(1,"line %0d word %0d is %h",l,w,ram.mem[FB+l*words+w]);
    end
  endtask
  task frame;
    wait(dut.vctl[0]); picture; good=0;
    @(posedge vsync); @(posedge pix_clk); check=1; @(negedge vsync); @(posedge vsync); check=0;
    if (good!=pw*ph_) $fatal(1,"%0d pixels",good);
    if (underrun) $fatal(1,"underrun");
  endtask
  initial begin
    void'($value$plusargs("mode=%b",key_mode)); void'($value$plusargs("depth2=%b",key_depth2));
    size; #1; for (int i=0;i<2097152;i++) ram.mem[i]=$urandom;
    repeat(8) @(posedge mem_clk); #1 locked=1;
    fork
      frame;
      wait(progress==8'h87);
    join
    for (int i=0;i<3;i++) $display("CYCLES %0d kHz %s: loop %0.1f, store %0.1f, copy %0.1f, call %0.1f (cache %0d)",CLK_KHZ/4,
      i==0?"ROM, translated":i==1?"SDRAM, translated":"SDRAM, untranslated",
      ram.mem['h8000/4+4*i]/256.0,ram.mem['h8000/4+4*i+1]/256.0,ram.mem['h8000/4+4*i+2]/256.0,
      ram.mem['h8000/4+4*i+3]/256.0,CACHE);
    wait(text.len()==9); if (text!="nano68k\r\n") $fatal(1,"serial text %s",text);
    if ($test$plusargs("keys")) begin       // echo, then restart from the terminal
      key("x"); wait(text.len()==10); if (text[9]!="x") $fatal(1,"echo");
      key(8'h12); wait(cpu_reset); wait(progress==1); wait(progress==8'h87); wait(text.len()==20);
      if (text.substr(11,19)!="nano68k\r\n") $fatal(1,"text after restart %s",text);
    end
    // A key change must redraw in the other depth, and the soak must notice bad memory.
    if ($test$plusargs("keys")) begin
      key_depth2=!key_depth2; wait(!dut.vctl[0]); frame;
      wait(progress==8'h87); expect_fail=1; ram.stuck=1; wait(progress==8'h47);
    end
    $display("PASS system mode=%0d depth2=%0d at %0d kHz, cache %0d",key_mode,key_depth2,CLK_KHZ,CACHE);
    $finish;
  end
  always @(posedge cpu_clk) if (halted) $fatal(1,"CPU halted at progress %h, address %h",progress,dut.pa);
  initial begin #250_000_000 $fatal(1,"timeout at progress %h, address %h",progress,dut.pa); end
endmodule
