`timescale 1ns/1ps
// Runs fault_test.S or irq_test.S on the CPU and MMU with a bus that has 128 KiB of RAM, a few test
// registers and bus errors everywhere else. +variant=1..7 must halt instead.
// +waits=SEED adds 0 to 5 wait clocks to every bus cycle.
module tb_fault;
  logic clk=0, rst_n=0; always #25 clk=~clk;
  wire [31:0] a; wire [15:0] wd; wire [1:0] state; wire uds,lds,halted;
  logic [15:0] mem [0:65535], win [0:4095];
  logic [15:0] rd, plain=0, sides=0, stepno=0, arm=0, page=0, reads=0, writes=0;
  // Interrupt requests stay until acknowledged. Handlers must see each exactly once.
  logic [7:1] pend=0; logic [15:0] raised [0:7]; logic [2:0] ipl=7, soon_level=0; int rate=0, soon=0;
  task raise(input [2:0] l);
    if (l!=0 && l!=7 && !pend[l]) begin pend[l]=1; raised[l]=raised[l]+1; end
  endtask
  int variant=0, seed=0, delay=0; bit waits;
  wire act = state!=1, wr = state==3;
  wire ena = !act || delay==0;
  wire ram = a<32'h20000, dev = a[31:12]==20'h40000, window = a[31:13]==19'h28800;
  wire bad = !(ram||dev||window) || (window && arm[7:0]!=0 && arm[15:8]==0) || (dev && wr && (uds||lds));
  TG68KdotC_Kernel dut(.clk, .nReset(rst_n), .clkena_in(ena), .data_in(rd), .IPL(ipl), .IPL_autovector(1'b1),
    .berr(act && ena && bad), .CPU(2'b11), .CPU030(1'b1), .EC030(1'b0), .s21_en(1'b0), .long_ack(1'b0),
    .data_in_hi(16'b0), .addr_out(a), .data_write(wd), .busstate(state), .nWr(), .nUDS(uds), .nLDS(lds), .halted);
  always_comb begin
    rd=16'hDEAD;
    if (ram) rd=mem[a[16:1]];
    else if (window) rd=win[a[12:1]];
    else if (dev) case (a[11:0])
      'hffe: rd=sides+1; 'h2: rd=sides; 'h4: rd=plain; 'ha: rd=stepno; 'hc: rd=variant;
      'h12: rd=reads; 'h14: rd=writes; 'h24: rd={8'b0,pend,1'b0};
      'h32,'h34,'h36,'h38,'h3a,'h3c: rd=raised[a[3:1]]; default: rd=0;
    endcase
  end
  int quiet=0;
  initial begin
    string hex; if (!$value$plusargs("hex=%s",hex)) hex="fault.hex";
    for (int i=0;i<65536;i++) mem[i]=(i>='h8000 && i<'hA800) ? 0 : 16'hA5A5;  // tables start empty
    for (int i=0;i<4096;i++) win[i]=0;
    $readmemh(hex,mem);
    void'($value$plusargs("variant=%d",variant)); waits=$value$plusargs("waits=%d",seed)!=0;
    for (int i=0;i<8;i++) raised[i]=0;
    #220 rst_n=1; #(hex.substr(hex.len()-7,hex.len()-5)=="irq" ? 150_000_000 : 20_000_000) $fatal(1,"timeout at step %h, address %h",stepno,a);
  end
  always @(posedge clk) if (rst_n) begin
    if (^state===1'bx || (act && ^a===1'bx)) begin if ($time>2000) $fatal(1,"unknown bus"); end
    else begin
      if (waits) delay <= #1 ena ? $urandom%6 : delay-1;
      if (act && ena) begin
        if (window && arm[7:0]!=0) arm <= #1 arm[15:8]!=0 ? arm-16'h100 : arm-16'h1;
        if ($test$plusargs("trace")) $display("%0t %s %h %h%s step %h",$time,wr?"W":state==0?"F":"R",a,wr?wd:rd,bad?" BERR":"",stepno);
        if (ram && a[16:12]==page[4:0]) begin if (wr) writes<=#1 writes+1; else reads<=#1 reads+1; end
        if (ram && wr) begin if (!uds) mem[a[16:1]][15:8] <= #1 wd[15:8]; if (!lds) mem[a[16:1]][7:0] <= #1 wd[7:0]; end
        if (window && wr && !bad) win[a[12:1]] <= #1 wd;
        if (dev && a[11:0]=='hffe && !wr) sides <= #1 sides+1;
        if (dev && wr && !bad) case (a[11:0])
          'h2: sides<=#1 wd; 'h4: plain<=#1 wd; 'h6: arm<=#1 wd;
          'h20: begin if (rate==0) for (int i=0;i<8;i++) raised[i]=0; rate=wd; end 'h22: pend[wd[2:0]]=0; 'h28: raise(wd[2:0]);
          'h2a: begin soon=40; soon_level=wd[2:0]; end
          'h10: begin page<=#1 wd; reads<=#1 0; writes<=#1 0; end
          'ha: begin
            if (wd=='hBAD0) $fatal(1,"check failed in step %0d; fault %h ssw %h psr %h count %h type %h",stepno,
              {mem['hF824/2],mem['hF826/2]},mem['hF828/2],mem['hF82C/2],mem['hF81E/2],mem['hF822/2]);
            if (wd=='h600D) begin
              if (variant!=0) $fatal(1,"variant ran to the end");
              $display("PASS fault program, %0d clocks%s",$time/50,waits?" with waits":""); $finish;
            end
            stepno<=#1 wd;
          end
          default: ;
        endcase
      end
      if (rate!=0 && $urandom%rate==0) raise(3'(1+$urandom%6));
      if (soon!=0) begin soon--; if (soon==0) raise(soon_level); end
      ipl <= #1 7;
      for (int l=1;l<7;l++) if (pend[l]) ipl <= #1 ~3'(l);
      if (halted && variant==0) $fatal(1,"halted in step %0d at %h",stepno,dut.addr_out);
      if (halted) begin
        if (stepno!='hAAAA) $fatal(1,"halted too early, step %h",stepno);
        if (act) $fatal(1,"bus active after halt");
        quiet++; if (quiet==300) begin $display("PASS variant %0d halts",variant); $finish; end
      end
    end
  end
endmodule
