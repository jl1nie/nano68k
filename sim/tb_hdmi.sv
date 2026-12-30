// Decode the serial lanes produced by the Gowin OSER10 model, started at a random time
// with a different reset delay to each lane.
module tb_hdmi;
  GSR GSR(.GSRI(1'b1));
  wire pix_clk, ser_clk, ser_reset; logic clk=0, fast=0, lock=0, reset=1, de=0, hsync=0, vsync=0; logic [7:0] gray=0;
  wire tmds_clk_p, tmds_clk_n; wire [2:0] tmds_d_p, tmds_d_n;
  always #1 fast=~fast;
  always #13.75 clk=~clk;
  hdmi_clock clocks(.*);
  int seed=1; real late [0:3]; logic [3:0] lane_reset=15;
  for (genvar i=0;i<4;i++) begin : g_late
    always @(ser_reset) lane_reset[i] <= #(late[i]) ser_reset;
  end
  hdmi_out dut(.*,.ser_reset(lane_reset));
  logic [9:0] sh [0:3]; int bitpos=0; bit aligned=0;
  logic [7:0] sent [$]; int good=0; int n=0;
  function automatic bit is_ctl(input logic [9:0] s);
    is_ctl = s===10'b1101010100 || s===10'b0010101011 || s===10'b0101010100 || s===10'b1010101011;
  endfunction
  function automatic logic [7:0] decode(input logic [9:0] s);
    logic [7:0] d; d = s[9] ? ~s[7:0] : s[7:0]; decode[0]=d[0];
    for (int i=1;i<8;i++) decode[i] = s[8] ? d[i]^d[i-1] : ~(d[i]^d[i-1]);
  endfunction
  always @(ser_clk) begin
    #0.5;
    if (!reset) begin
      for (int i=0;i<3;i++) begin
        sh[i]={tmds_d_p[i],sh[i][9:1]};
        if (tmds_d_n[i]!==~tmds_d_p[i]) $fatal(1,"lane %0d not differential",i);
      end
      sh[3]={tmds_clk_p,sh[3][9:1]};
      if (sh[3]===10'b0000011111) begin
        if (aligned && bitpos!=9) $fatal(1,"clock lane period");
        aligned=1; bitpos=0;
        if (!is_ctl(sh[0])) begin
          if (sent.size()==0 || decode(sh[0])!==sent[0] || decode(sh[1])!==sent[0] || decode(sh[2])!==sent[0])
            $fatal(1,"serial byte %0d: %h %h %h",good,decode(sh[0]),decode(sh[1]),decode(sh[2]));
          void'(sent.pop_front()); good++;
        end else if (good>0 && good<300) $fatal(1,"lost data");
      end else bitpos++;
    end
  end
  initial begin
    void'($value$plusargs("seed=%d",seed)); void'($urandom(seed));
    for (int i=0;i<4;i++) late[i]=($urandom%300)/100.0;
    #(100+($urandom%2000)/100.0) lock=1;
    repeat(20) @(negedge pix_clk); reset=0; repeat(40) @(negedge pix_clk);
    for (n=0;n<300;n++) begin de=1; gray=n*37; sent.push_back(gray); @(negedge pix_clk); end
    de=0; repeat(20) @(negedge pix_clk);
    if (good!=300) $fatal(1,"%0d bytes",good);
    $display("PASS HDMI serial lanes"); $finish;
  end
  initial begin #50000 $fatal(1,"timeout, step %0d, reset %b, %0d bytes",clocks.step,ser_reset,good); end
endmodule
