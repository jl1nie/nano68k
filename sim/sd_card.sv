`timescale 1ns/1ps
// SD card in SPI mode, as far as the ROM and driver use it. Faults are set from outside.
module sd_card(input logic sck, mosi, cs_n, output logic miso);
  parameter int SECTORS = 64;
  bit present=1, v2=1, high_capacity=1;
  int polls=2;                                   // ACMD41 answers before ready
  int bad_crc=-1, bad_token=-1, silent=-1;       // sector to fail once (bad_crc) or always
  int bad_tokens=1;                              // consecutive sectors from bad_token
  bit reject=0;   // the next written block
  int busy_bytes=20; logic [7:0] status=0;   // second byte of the next CMD13 answer
  logic [7:0] mem [0:SECTORS*512-1];
  logic [7:0] out[$], cmd[$], data[$]; logic [7:0] in, sh; int nbits=0, warm=0, writes=0;
  bit idle=1, ready=0, app=0, longer=0, cut=0, crc_on=0, reading=0, writing=0; int wsec; realtime rose=-1e6;
  function automatic [6:0] crc7(input [6:0] c, input [7:0] b);
    for (int i=7;i>=0;i--) c={c[5:0],1'b0}^((c[6]^b[i])?7'h09:7'h0); return c;
  endfunction
  function automatic [15:0] crc16(input [15:0] c, input [7:0] b);
    for (int i=7;i>=0;i--) c={c[14:0],1'b0}^((c[15]^b[i])?16'h1021:16'h0); return c;
  endfunction
  task put(input [7:0] b); out.push_back(b); endtask
  task command;
    logic [6:0] c; logic [31:0] arg; logic [5:0] n; logic [15:0] d; int sec; bit was_app;
    c=0; for (int i=0;i<5;i++) c=crc7(c,cmd[i]);
    n=cmd[0][5:0]; arg={cmd[1],cmd[2],cmd[3],cmd[4]}; was_app=app; app=0; out.delete(); put(8'hff);
    if ((crc_on || n==0 || n==8) && cmd[5]!=={c,1'b1}) begin put(8'h08|8'(idle)); return; end
    // A real card did this: the answer to CMD8 or CMD58 not read to its end, and the next command is illegal.
    longer=0; if (cut) begin cut=0; if (n!=0) begin put(8'h04|8'(idle)); return; end end
    sec = high_capacity ? arg : arg/512;
    if (n==0) begin if (warm<74) $fatal(1,"card: %0d clocks before CMD0",warm); idle=1; ready=0; crc_on=0; put(1); end
    else if (n==8 && v2) begin longer=1; put(8'(idle)); put(0); put(0); put(arg[15:8]); put(arg[7:0]); end
    else if (n==55) begin app=1; put(8'(idle)); end
    else if (n==41 && was_app) begin
      if (v2 && high_capacity && !arg[30]) $fatal(1,"card: HCS missing");
      if (polls>0) polls--; else begin idle=0; ready=1; end
      put(8'(idle)); end
    else if (n==58) begin longer=1; put(8'(idle)); put({ready,high_capacity,6'b0}); put(8'hff); put(8'h80); put(0); end
    else if (n==59) begin crc_on=arg[0]; put(8'(idle)); end
    else if (n==16 && ready) begin if (arg!=512) $fatal(1,"card: block length"); put(0); end
    else if (n==13 && ready) begin put(0); put(status); status=0; end
    else if (n==9) begin                         // capacity, from the size of the model
      logic [127:0] csd; csd=0;
      if (high_capacity) begin csd[127:126]=1; csd[83:80]=9; csd[69:48]=22'(SECTORS/1024-1); end
      else begin csd[83:80]=9; csd[73:62]=12'(SECTORS/16-1); csd[49:47]=2; end
      put(8'(idle)); put(8'hff); put(8'hff); put(8'hfe); d=0;
      for (int i=15;i>=0;i--) begin put(csd[8*i +: 8]); d=crc16(d,csd[8*i +: 8]); end
      put(d[15:8]); put(d[7:0]);
    end
    else if ((n==17 || n==24) && ready) begin
      if (!high_capacity && arg%512!=0) $fatal(1,"card: unaligned address");
      if (sec>=SECTORS) begin put(8'h40); return; end
      put(0);
      if (n==24) begin writing=1; wsec=sec; data.delete(); end
      else if (sec==silent) ;
      else begin
        for (int i=0;i<5;i++) put(8'hff);
        if (bad_token>=0 && sec>=bad_token && sec<bad_token+bad_tokens) begin put(8'h08); return; end
        put(8'hfe); d=0;
        for (int i=0;i<512;i++) begin put(mem[sec*512+i]); d=crc16(d,mem[sec*512+i]); end
        if (sec==bad_crc) begin d^=16'h0100; bad_crc=-1; end
        put(d[15:8]); put(d[7:0]);
      end
    end else put(8'h04|8'(idle));
  endtask
  task take(input [7:0] b);
    if (writing) begin
      if (data.size()==0 && b==8'hff) return;
      if (data.size()==0 && b!=8'hfe) $fatal(1,"card: start token %h",b);
      data.push_back(b);
      if (data.size()==515) begin
        logic [15:0] d; d=0; writing=0; for (int i=1;i<=512;i++) d=crc16(d,data[i]);
        if (d!=={data[513],data[514]}) put(8'heb);
        else if (reject) begin put(8'hed); reject=0; end
        else begin
          for (int i=0;i<512;i++) mem[wsec*512+i]=data[i+1];
          writes++; put(8'he5); for (int i=0;i<busy_bytes;i++) put(0); put(8'h0f);
        end
        data.delete();
      end
    end else if (cmd.size()!=0 || b[7:6]==2'b01) begin
      cmd.push_back(b); if (cmd.size()==6) begin command; cmd.delete(); end
    end
  endtask
  initial sh=8'hff;
  assign miso = (present && !cs_n) ? sh[7] : 1'b1;
  always @(posedge sck) if (present) begin
    if (idle && $realtime-rose<2500) $fatal(1,"card: clock above 400 kHz before ready");
    if (idle) rose=$realtime;
    if (cs_n) warm++;
    else begin in={in[6:0],mosi}; nbits++; if (nbits==8) take(in); end
  end
  always @(negedge sck) if (present && !cs_n) #14 begin
    if (nbits==8) begin nbits=0; sh=out.size() ? out.pop_front() : 8'hff; end else sh={sh[6:0],1'b1};
  end
  always @(posedge cs_n) begin if (longer && out.size()!=0) cut=1; longer=0; nbits=0; out.delete(); cmd.delete(); data.delete(); writing=0; sh=8'hff; end
endmodule
