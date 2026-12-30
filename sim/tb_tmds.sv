// Exhaustive DVI encoder check against an independent decoder.
module tb_tmds;
  logic clk=0; always #5 clk=~clk;
  logic reset, de; logic [1:0] ctl; logic [7:0] data; wire [9:0] q;
  tmds_encoder dut(.*);
  integer total=0, seed=1; logic [7:0] want; logic valid=0;
  function automatic bit is_ctl(input logic [9:0] s);
    is_ctl = s===10'b1101010100 || s===10'b0010101011 || s===10'b0101010100 || s===10'b1010101011;
  endfunction
  function automatic logic [7:0] decode(input logic [9:0] s);
    logic [7:0] d;
    d = s[9] ? ~s[7:0] : s[7:0];
    decode[0]=d[0];
    for (int i=1;i<8;i++) decode[i] = s[8] ? d[i]^d[i-1] : ~(d[i]^d[i-1]);
  endfunction
  task automatic step(input logic e, input logic [1:0] c, input logic [7:0] d);
    int edges;
    @(negedge clk); de=e; ctl=c; data=d;
    repeat(dut.LATENCY) @(posedge clk);
    #1;
    if (!e) begin
      case (c)
        0: if (q!==10'b1101010100) $fatal(1,"control 0");
        1: if (q!==10'b0010101011) $fatal(1,"control 1");
        2: if (q!==10'b0101010100) $fatal(1,"control 2");
        3: if (q!==10'b1010101011) $fatal(1,"control 3");
      endcase
      total=0;
    end else begin
      if (decode(q)!==d) $fatal(1,"data %h sent as %b",d,q);
      edges=0; for (int i=0;i<8;i++) edges+=q[i]^q[i+1];
      if (edges>5) $fatal(1,"%h has %0d transitions",d,edges);
    end
  endtask
  // Disparity is tracked on every clock, since step holds a value.
  always @(posedge clk) begin
    #2;
    if (is_ctl(q)) total=0;
    else begin
      total += 2*$countones(q)-10;
      if (total>10 || total<-10) $fatal(1,"disparity %0d",total);
    end
  end
  initial begin
    reset=1; de=0; ctl=0; data=0; repeat(4) @(posedge clk); reset=0;
    for (int c=0;c<4;c++) step(0,c[1:0],0);
    for (int d=0;d<256;d++) step(1,0,d[7:0]);
    repeat(20000) step($urandom(seed)%50!=0,$urandom,$urandom);
    $display("PASS TMDS encoder"); $finish;
  end
endmodule
