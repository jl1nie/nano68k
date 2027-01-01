// Scanout reading the SDRAM model while the exerciser saturates the CPU port. +turn=1|2 with mode 0: the portrait picture of
// docs/video/portrait.md. +measure: instead of the exerciser another master that only reads for a frame, then only writes for one, at
// random places and without a pause, to print the CPU port's throughput.
`timescale 1ns/1ps
module tb_mem_video;
  parameter int CLK_KHZ = 64800;
  logic clk=0, pix_clk=0; always #(500000.0/CLK_KHZ) clk=~clk; always #6.734 pix_clk=~pix_clk;
  logic reset=1, pix_reset=1, redraw=0, enable=0, mode=1, depth2=1; wire ready;
  logic [1:0] turn=0;
  wire portrait = !mode && (turn==1 || turn==2);
  wire [6:0] words = portrait ? (depth2?48:24) : mode ? (depth2?70:35) : (depth2?80:40);
  wire [10:0] lines = portrait ? 1280 : mode ? 832 : 720;
  wire drawn, failed, soaked, underrun;
  wire c_req,c_we,c_gnt,c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata,c_rdata;
  wire v_req,v_gnt,v_rvalid; wire [20:0] v_addr; wire [3:0] v_len; wire [5:0] v_step; wire [31:0] v_rdata;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [31:0] dq_oe; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o;
  wire de,hsync,vsync; wire [7:0] gray;
  mem_test #(.BITS(17)) test(.clk,.reset,.ready,.redraw,.words,.lines,.drawn,.failed,.soaked,
    .req(t_req),.we(t_we),.addr(t_addr),.be(t_be),.wdata(t_wdata),.gnt(c_gnt && !hammer),.rvalid(c_rvalid && !hammer),.rdata(c_rdata));
  // The second master: one access at a time, like the CPU's bridge, but without any pause.
  bit hammer=0, h_write=0, h_wait=0; logic [20:0] h_addr=21'h10000; int grants=0;
  wire t_req,t_we; wire [20:0] t_addr; wire [3:0] t_be; wire [31:0] t_wdata;
  assign c_req = hammer ? !h_wait : t_req, c_we = hammer ? h_write : t_we, c_addr = hammer ? h_addr : t_addr,
         c_be = hammer ? 4'hf : t_be, c_wdata = hammer ? 32'(h_addr) : t_wdata;
  always @(posedge clk) begin
    if (c_req && c_gnt) begin grants++; if (hammer) begin h_addr <= {1'b1, 20'($urandom)}; if (!h_write) h_wait <= 1; end end
    if (c_rvalid) h_wait <= 0;
  end
  // Longest time from a CPU request to its grant.
  realtime asked=0, worst_wait=0; bit asking=0;
  always @(posedge clk) begin
    if (c_req && !asking && ready) begin asking=1; asked=$realtime; end
    if (c_req && c_gnt) begin if ($realtime-asked>worst_wait) worst_wait=$realtime-asked; asking=0; end
    if (!c_req) asking=0;
  end
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) ctl(.b_req(1'b0),.b_we(1'b0),.b_addr(21'd0),.b_len(4'd0),.b_be0(4'd0),.b_be1(4'd0),.b_wdata(32'd0),.b_gnt(),.b_wtake(),.b_rvalid(),.b_rdata(),.*);
  scanout video(.pix_clk,.pix_reset,.mem_clk(clk),.mem_reset(reset),.enable,.mode,.depth2,.turn,.base(21'd0),
    .palette(32'hffaa5500),.underrun,.base_taken(),.req(v_req),.gnt(v_gnt),.addr(v_addr),.len(v_len),.step(v_step),.rvalid(v_rvalid),.rdata(v_rdata),
    .de,.hsync,.vsync,.gray);
  sdram_board #(.CLK_KHZ(CLK_KHZ)) board(.*);
  int x=0,y=0,good=0; logic was_de=0, check=0;
  int px,py,pw,ph;
  always @(negedge pix_clk) begin
    if (de) begin
      if (check && x>=px && x<px+pw && y>=py && y<py+ph) begin
        logic [1:0] s; int w, b, v; b=x-px; v=y-py;
        if (turn==1 && portrait) begin v=x; b=719-y; end
        if (turn==2 && portrait) begin v=1279-x; b=y; end
        w=depth2 ? b/16 : b/32;
        s=w[4:3]^{2{(v/32)%2==1}};
        if (!depth2) s={2{b%2==0 ? s[1] : s[0]}};
        if (gray!=={4{s}}) $fatal(1,"pixel %0d,%0d is %h, want %h",x,y,gray,{4{s}});
        good++;
      end
      x++;
    end else if (was_de) begin x=0; y++; end
    if (vsync) begin x=0; y=0; end
    was_de=de;
  end
  // Portrait: how long before its first scanline each strip was complete.
  realtime done_at[$]; real margin=1.0e9; logic was_done=0; int strips=0;
  always @(posedge clk) begin
    if (video.turned.done_tgl!==was_done && enable) done_at.push_back($realtime);
    was_done=video.turned.done_tgl;
  end
  always @(posedge pix_clk) if (video.turned.first_line && done_at.size()!=0) begin
    real m; m=($realtime-done_at.pop_front())/(1650*13.468); strips++;
    if (m<margin) margin=m;
  end
  // One frame of the second master, from vertical blank to vertical blank.
  task measure(input bit writes, output real mb);
    int n; realtime t;
    h_write=writes; @(posedge vsync); @(posedge clk); n=grants; t=$realtime; @(negedge vsync); @(posedge vsync); @(posedge clk);
    mb=(grants-n)*4000.0/($realtime-t);
  endtask
  real mb_read, mb_write;
  initial begin
    void'($value$plusargs("turn=%d",turn));
    void'($value$plusargs("mode=%b",mode)); void'($value$plusargs("depth2=%b",depth2));
    px=mode?400:0; py=mode?124:0; pw=mode?1120:1280; ph=mode?832:720; if (!mode) ph=720;
    repeat(8) @(posedge clk); #1 reset=0; @(posedge pix_clk) #1 pix_reset=0;
    if ($test$plusargs("measure")) begin
      // The picture is put there directly; the second master then has the port all the time.
      for (int l=0;l<lines;l++) for (int w=0;w<words;w++) begin
        logic [1:0] s; s=w[4:3]^{2{l[5]}}; board.ram.mem[l*words+w]={16{s}};
      end
      hammer=1; wait(ready); repeat(20) @(posedge clk); worst_wait=0;
      @(posedge clk) #1 enable=1;
      @(posedge vsync); @(posedge pix_clk); check=1;
      measure(0,mb_read); measure(1,mb_write);
      if (good<2*pw*ph || underrun) $fatal(1,"%0d pixels, underrun %b",good,underrun);
      if (portrait && strips<45) $fatal(1,"%0d strips timed",strips);
      $display("CPU %0d kHz depth2=%0d turn=%0d: reads %0.1f MB/s, writes %0.1f MB/s, longest wait %0.0f ns",
        CLK_KHZ,depth2,turn,mb_read,mb_write,worst_wait);
      if (portrait) $display("CPU %0d kHz depth2=%0d turn=%0d: strips ready at least %0.2f lines early",CLK_KHZ,depth2,turn,margin);
    end else begin
      wait(drawn); #1 redraw=1; repeat(30) @(posedge clk); #1 redraw=0; if (drawn) $fatal(1,"no redraw"); wait(drawn);
      @(posedge clk) #1 enable=1;
      @(posedge vsync); @(posedge pix_clk); check=1; @(negedge vsync); @(posedge vsync); check=0;
      if (good!=pw*ph) $fatal(1,"%0d pixels",good);
      if (underrun) $fatal(1,"underrun");
      if (failed || !soaked) $fatal(1,"memory test failed=%b soaked=%b",failed,soaked);
      // The exerciser must notice a corrupted word.
      for (int i=0;i<131072;i+=64) board.ram.mem[i][5]=!board.ram.mem[i][5];
      for (int i=0;i<2500000 && !failed;i++) @(posedge clk);
      if (!failed) $fatal(1,"corruption missed");
    end
    if (worst_wait>600) $fatal(1,"CPU waited %0.0f ns",worst_wait);
    $display("PASS video from SDRAM mode=%0d depth2=%0d turn=%0d at %0d kHz, longest CPU wait %0.0f ns",mode,depth2,turn,CLK_KHZ,worst_wait); $finish;
  end
endmodule
