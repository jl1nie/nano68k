`timescale 1ns/1ps
// Same programs and assertions as tb_restart.vhd, for RTL or a Gowin netlist.
// Select a case with +protect, +fetch, +movem, +discard or +nested.
// +waits=SEED holds each memory cycle for 0 to 5 clocks; idle cycles never wait.
// +norepair is a negative control: the repaired leaf is not stored.
module tb_audit;
  logic clk=0, rst_n=0, reboot=0;
  wire [15:0] a, wr;
  wire high, nw, uds, lds;
  wire [1:0] state;
  logic [15:0] rd, leaf;
  logic [15:0] mem [0:2047];
  bit protect, fetch, movem, discard, nested, norepair;
  m0_audit dut(.clk(clk), .reset_n(rst_n), .ena(ena), .berr(1'b0),
               .ipl(3'b111), .rd(rd), .addr(a), .wr(wr),
               .high(high), .nw(nw), .uds(uds), .lds(lds), .bus_state(state));
  always #31.25 clk=~clk;
  bit waits; int seed, delay=0, waited=0;
  wire ena = !waits || state==1 || delay==0;
  initial waits=$value$plusargs("waits=%d",seed);
  always @(posedge clk) if (waits) begin
    if (ena) delay <= #1 $urandom(seed)%6; else begin delay <= #1 delay-1; waited++; end
  end
  final if (waits && waited<50) $fatal(1,"only %0d wait clocks",waited);

  function automatic [15:0] prog(input int i);
    case (i)
      0: return 'hf039; 1: return 'h4c00; 2: return 0; 3: return 'h0210;
      4: return 'hf039; 5: return 'h4000; 6: return 0; 7: return 'h0200;
      8: return 'h23fc; 9: return 'h1122; 10: return 'h3344; 11: return 0;
      12: return 'h0ffe; 13: return 'h33fc; 14: return 'hcafe; 15: return 0;
      16: return 'h0600; default: return 'h60fe;
    endcase
  endfunction
  function automatic [15:0] multi(input int i);
    case (i)
      0: return 'h7011; 1: return 'h7222; 2: return 'h48b8; 3: return 3;
      default: return 'h0ffe;
    endcase
  endfunction
  function automatic [15:0] handler(input int i);
    case (i)
      0: return 'h33fc; 1: return 'h4019; 2: return 0; 3: return 'h2006;
      4: return 'hf000; 5: return 'h2400; default: return 'h4e73;
    endcase
  endfunction

  always @* begin
    rd = mem[a[11:1]];
    if (movem && a>=264 && a<274) rd=multi((a-264)/2);
    else if (discard && a==268) rd='h0ffe;
    else if (discard && a==4094) rd='h60e0;
    else if (discard && a>=4064 && a<4074) rd=prog(13+(a-4064)/2);
    else if ((fetch || discard) && a>=264 && a<=269)
      rd = a==264 ? 16'h4ef9 : a==266 ? 16'h0 : 16'h1000;
    else if (a>=248 && a<=283) rd=prog((a-248)/2);
    else if (a>=16384 && a<=16393) rd=prog(13+(a-16384)/2);
    else if (a>=768 && a<=781) rd=handler((a-768)/2);
    else case (a)
      2: rd = nested ? 16'h3e00 : 16'h0e00;
      6: rd = reboot ? 16'h0500 : 16'h00f8;
      10: rd='h0300;
      512: rd='h80c0;
      514: rd='haa00;
      528: rd='h7fff;
      530: rd=2;
      534: rd='h1000;
      1280: rd='h33fc;
      1282: rd='hbeef;
      1284: rd=0;
      1286: rd='h0602;
      'h1002: rd='h200a;
      'h2002: rd='h0019;
      'h2006: rd=leaf;
      'h200a: rd='h2019;
      default: ;
    endcase
  end

  task check(input bit ok, input string what);
    if (!ok) $fatal(1,"%s addr=%h wr=%h state=%b",what,a,wr,state);
  endtask

  bit speculative, second_leaf, fetched, vector_seen, rte_seen;
  int quiet, phase, slot;
  logic [15:0] saved_pc, first_word, last_word;
  logic [45:0] written;
  initial begin
    protect=$test$plusargs("protect"); fetch=$test$plusargs("fetch");
    movem=$test$plusargs("movem"); discard=$test$plusargs("discard");
    nested=$test$plusargs("nested"); norepair=$test$plusargs("norepair");
    leaf = protect ? 16'h401d : 16'h0;
    for (int i=0; i<2048; i++) mem[i]=0;
    saved_pc = movem ? 16'h010c : 16'h0108;
    first_word = movem ? 16'h0011 : 16'h1122;
    last_word = movem ? 16'h0022 : 16'h3344;
    phase=fetch; written=0; quiet=0;
    #500 rst_n=1;
  end
  initial begin
    wait(reboot); rst_n=0;
    #500 rst_n=1;
  end
  initial begin
    repeat(waits ? 12000 : 3000) begin
      // Settled bus values just before the edge that commits them.
      @(negedge clk); #30;
      if (!ena) check(!$isunknown(state),"unknown bus");
      else if (reboot) begin
        if (rst_n && state==0 && !high && a=='h500) fetched=1;
        if (rst_n && state==3) begin
          check(fetched && !high && a=='h602 && wr=='hbeef && {nw,uds,lds}==0,"reboot write");
          $display("PASS nested reset recovery");
          $finish;
        end
      end else if (rst_n) begin
        check(!$isunknown(state) && (state==1 || !$isunknown({high,a})),"unknown bus");
        if (state==2 && a=='h2006) speculative=1;
        if (nested && second_leaf) begin
          check(state==1,"not quiet");
          quiet++;
          if (quiet==256) begin
            $display("PASS nested fault bus quiescence");
            reboot=1;
          end
        end
        if (nested && state==2 && a=='h200e) begin
          check(phase==1 && speculative,"early second leaf");
          second_leaf=1;
        end
        if (nested && phase==1) check(state!=3 && a!=8,"nested activity");
        if (discard && state==3) begin
          check(speculative && !high && a=='h600 && wr=='hcafe && {nw,uds,lds}==0,"discard write");
          $display("PASS discarded fetch");
          $finish;
        end
        if (state==2 && a==8) begin
          check(phase==1 && !vector_seen,"vector");
          vector_seen=1;
        end
        if (state==2 && a=='hda4 && phase==2) rte_seen=1;
        if (fetch && state==0 && a=='h4000) begin
          check(phase==2 && rte_seen,"early fetch");
          phase=3;
        end
        if (state==3) begin
          check({nw,uds,lds}==0 && !high && !a[0],"strobes");
          if (a=='hffe) begin
            check(!fetch && phase==0 && wr==first_word,"first word");
            phase=1;
          end else if (a>='hda4 && a<='hdfe) begin
            slot=(a-'hda4)/2;
            check(phase==1 && !written[slot],"frame slot");
            check(!$isunknown(wr) || a>='hde4,"unknown frame word");
            written[slot]=1;
            mem[a[11:1]] <= #40 wr;
          end else if (a=='h2006) begin
            check(phase==1 && vector_seen && wr=='h4019,"repair");
            check(&written && mem['hda4/2]=='h2700,"frame");
            check(mem['hda6/2]==0 && mem['hda8/2]==(fetch ? 16'h1000 : saved_pc),"stacked PC");
            check(mem['hdaa/2]=='hb008 && mem['hdae/2]==(fetch ? 16'h5066 : 16'h0125),"format or SSW");
            check(fetch || mem['hdbe/2]==last_word,"pending word");
            check(mem['hdb4/2]==0 && mem['hdb6/2]=='h1000,"fault address");
            if (!norepair) leaf <= #40 wr;
            phase=2;
          end else if (a=='h4000) begin
            check(!fetch && phase==2 && rte_seen && wr==last_word,"resumed word");
            phase=3;
          end else if (a=='h600) begin
            check(phase==3 && wr=='hcafe,"marker");
            $display("PASS restart movem=%0d fetch=%0d protect=%0d",movem,fetch,protect);
            $finish;
          end else check(0,"unexpected write");
        end
      end
    end
    $fatal(1,"timeout");
  end
endmodule
