// Scanout reading the SDRAM model while the exerciser saturates the CPU port.
`timescale 1ns/1ps
module tb_mem_video;
  parameter int CLK_KHZ = 64800;
  logic clk=0, pix_clk=0; always #(500000.0/CLK_KHZ) clk=~clk; always #6.734 pix_clk=~pix_clk;
  logic reset=1, pix_reset=1, redraw=0, enable=0, mode=1, depth2=1; wire ready;
  wire [6:0] words = mode ? (depth2?70:35) : (depth2?80:40); wire [9:0] lines = mode ? 832 : 720;
  wire drawn, failed, soaked, underrun;
  wire c_req,c_we,c_gnt,c_rvalid; wire [20:0] c_addr; wire [3:0] c_be; wire [31:0] c_wdata,c_rdata;
  wire v_req,v_gnt,v_rvalid; wire [20:0] v_addr; wire [3:0] v_len; wire [31:0] v_rdata;
  wire cke,cs_n,ras_n,cas_n,we_n; wire [31:0] dq_oe; wire [3:0] dqm; wire [1:0] ba; wire [10:0] a; wire [31:0] dq_i,dq_o;
  wire de,hsync,vsync; wire [7:0] gray;
  mem_test #(.BITS(17)) test(.clk,.reset,.ready,.redraw,.words,.lines,.drawn,.failed,.soaked,
    .req(c_req),.we(c_we),.addr(c_addr),.be(c_be),.wdata(c_wdata),.gnt(c_gnt),.rvalid(c_rvalid),.rdata(c_rdata));
  sdram_ctl #(.CLK_KHZ(CLK_KHZ)) ctl(.*);
  scanout video(.pix_clk,.pix_reset,.mem_clk(clk),.mem_reset(reset),.enable,.mode,.depth2,.base(21'd0),
    .palette(32'hffaa5500),.underrun,.base_taken(),.req(v_req),.gnt(v_gnt),.addr(v_addr),.len(v_len),.rvalid(v_rvalid),.rdata(v_rdata),
    .de,.hsync,.vsync,.gray);
  sdram_board #(.CLK_KHZ(CLK_KHZ)) board(.*);
  int x=0,y=0,good=0; logic was_de=0, check=0;
  int px,py,pw,ph;
  always @(negedge pix_clk) begin
    if (de) begin
      if (check && x>=px && x<px+pw && y>=py && y<py+ph) begin
        logic [1:0] s; int w, b; b=x-px; w=depth2 ? b/16 : b/32;
        s=w[4:3]^{2{((y-py)/32)%2==1}};
        if (!depth2) s={2{b%2==0 ? s[1] : s[0]}};
        if (gray!=={4{s}}) $fatal(1,"pixel %0d,%0d is %h, want %h",x,y,gray,{4{s}});
        good++;
      end
      x++;
    end else if (was_de) begin x=0; y++; end
    if (vsync) begin x=0; y=0; end
    was_de=de;
  end
  initial begin
    void'($value$plusargs("mode=%b",mode)); void'($value$plusargs("depth2=%b",depth2));
    px=mode?400:0; py=mode?124:0; pw=mode?1120:1280; ph=mode?832:720;
    repeat(8) @(posedge clk); #1 reset=0; @(posedge pix_clk) #1 pix_reset=0;
    wait(drawn); #1 redraw=1; repeat(30) @(posedge clk); #1 redraw=0; if (drawn) $fatal(1,"no redraw"); wait(drawn);
    @(posedge clk) #1 enable=1;
    @(posedge vsync); @(posedge pix_clk); check=1; @(negedge vsync); @(posedge vsync); check=0;
    if (good!=pw*ph) $fatal(1,"%0d pixels",good);
    if (underrun) $fatal(1,"underrun");
    if (failed || !soaked) $fatal(1,"memory test failed=%b soaked=%b",failed,soaked);
    // The exerciser must notice a corrupted word.
    for (int i=0;i<131072;i+=64) board.ram.mem[i][5]=!board.ram.mem[i][5];
    repeat(2500000) begin @(posedge clk); if (failed) begin
      $display("PASS video from SDRAM mode=%0d depth2=%0d at %0d kHz",mode,depth2,CLK_KHZ); $finish; end end
    $fatal(1,"corruption missed");
  end
endmodule
