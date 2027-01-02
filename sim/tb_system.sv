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
  wire sd_clk, sd_mosi, sd_cs_n, sd_miso;
  sd_card #(.SECTORS(64)) card(.sck(sd_clk),.mosi(sd_mosi),.cs_n(sd_cs_n),.miso(sd_miso));
  sdram_fast ram(.clk(mem_clk),.*);

  string hex; int poke; logic [7:0] code=8'h0c;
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
  // After the bench's HELLO (+input) the line is framed: frames are taken out, a doubled 10 is one console byte.
  bit framed=0; int dle=0, answers=0; logic [7:0] answer[$];
  always @(negedge uart_tx) if (locked && !cpu_reset) begin
    #(BIT*1.5); for (int i=0;i<8;i++) begin line[i]=uart_tx; #BIT; end
    if (!uart_tx) $fatal(1,"serial framing");
    if (dle==0 && framed && line==8'h10) dle=1;
    else if (dle==1 && line!=8'h10) begin dle=2; answer={line}; end
    else if (dle==2) begin
      answer.push_back(line);
      if (answer.size()>2 && answer.size()==int'(answer[1])+4) begin
        if (answer[0]!=8'h20 || answer[1]!=6 || answer[2]!=1 || answer[3]!=2 || crc(answer)!=0) $fatal(1,"HELLO answer");
        answers++; dle=0;
      end
    end else begin text={text,string'(line)}; dle=0; end
  end
  task key(input [7:0] b);
    uart_rx=0; #BIT; for (int i=0;i<8;i++) begin uart_rx=b[i]; #BIT; end uart_rx=1; #BIT;
  endtask
  always @(posedge cpu_clk) if (dut.device_reset) begin @(negedge cpu_clk); if (dut.vctl!=0) $fatal(1,"RESET left the display on"); end
  // CRC-16 CCITT, start FFFF; zero over a frame with its CRC.
  function automatic logic [15:0] crc(logic [7:0] s[$]);
    logic [15:0] c; c=16'hffff;
    foreach (s[i]) begin c^={s[i],8'd0}; repeat (8) c=c[15]?{c[14:0],1'b0}^16'h1021:{c[14:0],1'b0}; end
    return c;
  endfunction
  task send_frame(input logic [7:0] code, input logic [7:0] data[$]);
    logic [7:0] f[$]; logic [15:0] c;
    f={code,8'(data.size())}; foreach (data[i]) f.push_back(data[i]);
    c=crc(f); f.push_back(c[15:8]); f.push_back(c[7:0]);
    key(8'h10); foreach (f[i]) key(f[i]);
  endtask
  task send_input(input logic [55:0] keys, input logic [7:0] btn, input logic [15:0] x, y, input logic [7:0] w);
    send_frame(8'h21,'{keys[55:48],keys[47:40],keys[39:32],keys[31:24],keys[23:16],keys[15:8],keys[7:0],btn,
                       x[15:8],x[7:0],y[15:8],y[7:0],w});
  endtask
  function automatic bit ends_with(string s);
    return text.len()>=s.len() && text.substr(text.len()-s.len(),text.len()-1)==s;
  endfunction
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
    if ($value$plusargs("card=%s",hex)) begin       // boot instead
      $readmemh(hex,card.mem,8*512); card.present=1;
      if ($test$plusargs("old")) begin card.v2=0; card.high_capacity=0; end
      void'($value$plusargs("crc=%d",card.bad_crc)); void'($value$plusargs("token=%d",card.bad_token));
      void'($value$plusargs("silent=%d",card.silent));
      if ($value$plusargs("poke=%d",poke)) card.mem[poke]^=8'h10;
      if ($test$plusargs("input")) begin       // input_image.S: a key and a movement as the PC sends them
        while (!ends_with("input ready\r\n")) @(posedge cpu_clk);   // a loop: wait() on a string breaks Verilator 5.032's C++
        framed=1; send_frame(8'h20,'{8'd1,8'd0});
        send_input(56'h0,0,16'd100,16'd200,8'd10);                       // sets the counters
        send_input(56'h02_04_05_06_07_08_09,0,16'd100,16'd200,8'd10);
        send_input(56'h02_04_05_06_07_08_09,8'd1,16'd97,16'd205,8'd9);
        while (!(ends_with("input done\r\n") || ends_with("record\r\n") || ends_with("changed something\r\n"))) @(posedge cpu_clk);
        if (!ends_with("input done\r\n") || answers!=1) $fatal(1,"input: %s",text);
        $display("PASS input at %0d kHz: a key and a movement through the queue at level 4",CLK_KHZ); $finish;
      end
      void'($value$plusargs("code=%h",code)); expect_fail=code[6];
      hex="?"; void'($value$plusargs("says=%s",hex)); hex={"nano68k\r\n",hex,"\r\n"};
      for (int i=0;i<hex.len();i++) if (hex[i]=="_") hex[i]=" ";
      if (code==8'h0c) hex={hex,"image ok\r\n"};
      wait(text.len()==hex.len());
      if (text!=hex) $fatal(1,"boot says %s, want %s",text,hex);
      if (progress!=code) $fatal(1,"progress %h",progress);
      if (code==8'h0c) for (int i=0;i<256;i++) if ({card.mem[20*512+2*i],card.mem[20*512+2*i+1]}!==16'(i*'h1235)) $fatal(1,"written block, word %0d",i);
      $display("PASS boot at %0d kHz: %s, code %h",CLK_KHZ,text.substr(9,text.len()-3),code); $finish;
    end
    card.present=0;
    fork
      frame;
      wait(progress==8'h87);
    join
    for (int i=0;i<3;i++) $display("CYCLES %0d kHz %s: loop %0.1f, store %0.1f, copy %0.1f, call %0.1f (cache %0d)",CLK_KHZ/4,
      i==0?"ROM, translated":i==1?"SDRAM, translated":"SDRAM, untranslated",
      ram.mem['h8000/4+4*i]/256.0,ram.mem['h8000/4+4*i+1]/256.0,ram.mem['h8000/4+4*i+2]/256.0,
      ram.mem['h8000/4+4*i+3]/256.0,CACHE);
    wait(text.len()==18); if (text!="nano68k\r\nno card\r\n") $fatal(1,"serial text %s",text);
    if ($test$plusargs("keys")) begin       // echo, then restart from the terminal
      key("x"); wait(text.len()==19); if (text[18]!="x") $fatal(1,"echo");
      key(8'h12); wait(cpu_reset); wait(progress==1); wait(progress==8'h87); wait(text.len()==38);
      if (text.substr(20,37)!="nano68k\r\nno card\r\n") $fatal(1,"text after restart %s",text);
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
