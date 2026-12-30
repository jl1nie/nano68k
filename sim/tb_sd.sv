`timescale 1ns/1ps
// SD controller against the card model, without a CPU.
module tb_sd;
  logic clk=0, reset=1; always #25 clk=~clk;
  logic go=0, buf_go=0, we=0; logic [8:1] a=0; logic [15:0] d=0; wire [15:0] q, buf_q; wire irq, sck, mosi, cs_n, miso;
  sd_spi dut(.*); sd_card card(.*);
  logic [15:0] r; int n;
  task access(input bit w, input [9:0] off, input [15:0] v);
    @(negedge clk); we=w; a=off[8:1]; d=v; go=!off[9]; buf_go=off[9]; #1 r=q; @(negedge clk); go=0; buf_go=0; we=0;
    if (off[9]) r=buf_q;
  endtask
  task want(input [15:0] exp, input string what); if (r!==exp) $fatal(1,"%s: %h, want %h",what,r,exp); endtask
  task finish(input [15:0] exp, input string what);
    n=0; do begin access(0,4,0); n++; end while (r[0] && n<200000); want(exp,what);
  endtask
  task xch(input [7:0] b); access(1,6,b); access(1,2,1); finish(2,"byte"); access(0,6,0); endtask
  function automatic [7:0] crc7(input [39:0] m);
    logic [6:0] c; c=0; for (int i=39;i>=0;i--) c={c[5:0],1'b0}^((c[6]^m[i])?7'h09:7'h0); return {c,1'b1};
  endfunction
  task cmd(input [5:0] n, input [31:0] arg, input [7:0] exp);
    logic [47:0] m; m={2'b01,n,arg,crc7({2'b01,n,arg})}; xch(8'hff);
    for (int i=0;i<6;i++) xch(m[47-8*i -: 8]);
    r=8'hff; for (int i=0;i<10 && r[7];i++) xch(8'hff);
    want(exp,"response");
  endtask
  task off; access(1,0,16'h0002); xch(8'hff); endtask
  task on; access(1,0,16'h0003); endtask
  function automatic [15:0] pat(input int s, i); return 16'(s*4099+i*257+(i>>3)); endfunction
  task fill(input int s); for (int i=0;i<256;i++) access(1,10'h200+2*i,pat(s,i)); endtask
  initial begin
    for (int i=0;i<64*512;i++) card.mem[i]=$urandom;
    repeat(3) @(negedge clk); reset=0; card.polls=1;
    access(0,0,0); want(0,"control after reset"); access(0,4,0); want(0,"status after reset");
    access(1,0,16'h1900); for (int i=0;i<10;i++) xch(8'hff);
    access(1,2,1); repeat(2000) @(negedge clk); access(0,4,0); want(2,"done"); if (irq) $fatal(1,"interrupt while disabled");
    access(1,0,16'h1901); cmd(0,0,1); cmd(8,32'h1aa,1); for (int i=0;i<4;i++) xch(8'hff); want(8'haa,"echo");
    do begin cmd(55,0,1); xch(8'hff); cmd(41,32'h40000000,card.polls==0?0:1); end while (r[0]);
    cmd(59,1,0); on;
    // read
    for (int s=3;s<6;s++) begin
      cmd(17,s,0); access(1,2,2); if (irq) $fatal(1,"early interrupt"); access(1,2,1); access(1,2,3); // ignored while busy
      finish(2,"read"); if (!irq) $fatal(1,"no interrupt"); access(1,4,2); if (irq) $fatal(1,"interrupt stays");
      for (int i=0;i<256;i++) begin access(0,10'h200+2*i,0); want({card.mem[s*512+2*i],card.mem[s*512+2*i+1]},"data"); end
      off; on;
    end
    card.bad_crc=7; cmd(17,7,0); access(1,2,2); finish(6,"bad CRC"); off; on;
    cmd(17,7,0); access(1,2,2); finish(2,"read again"); off; on;
    card.bad_token=8; cmd(17,8,0); access(1,2,2); finish(16'ha,"error token"); access(0,6,0); want(8,"token value"); off; on;
    card.silent=9; cmd(17,9,0); access(1,2,2); repeat(20000) @(negedge clk); access(0,4,0); want(1,"waits for the token");
    access(1,2,0); access(0,4,0); want(0,"abort"); if (irq || sck) $fatal(1,"after abort"); off; on;
    // write
    for (int s=20;s<23;s++) begin
      card.busy_bytes=(s-20)*300; fill(s); cmd(24,s,0); xch(8'hff); access(1,6,16'hfe); access(1,2,3); finish(2,"write");
      if (card.out.size()!=0) $fatal(1,"did not wait for the card");
      for (int i=0;i<256;i++) if ({card.mem[s*512+2*i],card.mem[s*512+2*i+1]}!==pat(s,i)) $fatal(1,"card word %0d",i);
      off; on;
    end
    if (card.writes!=3) $fatal(1,"%0d writes",card.writes);
    cmd(17,21,0); access(1,2,2); finish(2,"read back"); access(0,10'h3fe,0); want(pat(21,255),"last word"); off; on;
    card.reject=1; cmd(24,30,0); access(1,6,16'hfe); access(1,2,3); finish(16'ha,"rejected write"); access(0,6,0); want(8'hed,"reply");
    if (card.writes!=3) $fatal(1,"rejected block written"); card.reject=0; off; on;
    cmd(24,31,0); access(1,6,16'hfe); access(1,2,3); repeat(3000) @(negedge clk); access(1,2,0); access(0,4,0); want(0,"abort of a write"); off; on;
    cmd(17,4,0); access(1,2,2); finish(2,"read after abort"); access(0,10'h200,0); want({card.mem[2048],card.mem[2049]},"data after abort"); off;
    card.present=0; on; xch(8'h40); want(8'hff,"missing card"); access(1,2,2); repeat(20000) @(negedge clk); access(0,4,0); want(1,"missing card reads");
    @(negedge clk) reset=1; @(negedge clk) reset=0; access(0,4,0); want(0,"reset"); if (!cs_n || sck || irq) $fatal(1,"pins after reset");
    $display("PASS SD controller"); $finish;
  end
  initial begin #100_000_000 $fatal(1,"timeout"); end
endmodule
