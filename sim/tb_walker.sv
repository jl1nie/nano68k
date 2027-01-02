module tb_walker;
  logic clk=0, reset=1, start=0, wr=0, probe=0, ack=0, err=0;
  logic [31:0] va, root, rdata;
  wire req, we, busy, done, wp, modified, ci, second;
  wire [31:0] addr, wdata;
  wire [19:0] ppn;
  wire [2:0] status;
  table_walker dut(.*);
  always #5 clk=~clk;
  task automatic tick;
    @(posedge clk); #1;
  endtask
  task automatic launch(input logic write_access);
    start=1; wr=write_access; va='h402300; root='h1010;
    tick();
    start=0; va=0; wr=0; root=0;
  endtask
  task automatic beat(input logic store, input [31:0] a,d, input logic fail);
    repeat(2) begin
      if ({busy,req,we,addr} !== {2'b11,store,a} ||
          (store && wdata!==d)) $fatal(1,"bad beat %h",a);
      tick();
    end
    rdata=d; ack=1; err=fail; tick(); ack=0; err=0;
  endtask
  task automatic result(input [2:0] code);
    if ({done,busy,req,status} !== {3'b110,code}) $fatal(1,"status %d",status);
    tick();
    if (done!==0) $fatal;
  endtask
  initial begin
    tick(); reset=0;
    launch(1);
    beat(0,'h1014,'h2012,0); beat(1,'h1014,'h201a,0);
    beat(0,'h2018,'h4041,0); beat(1,'h2018,'h4059,0);
    if ({ppn,wp,modified,ci} !== {20'h4,3'b011}) $fatal;
    result(0);
    launch(0); beat(0,'h1014,'h201e,0); beat(0,'h2018,'h4009,0);
    if ({wp,modified,ci} !== 3'b100) $fatal;
    result(0);
    launch(1); beat(0,'h1014,'h201e,0); beat(0,'h2018,'h4001,0); result(2);
    launch(1); beat(0,'h1014,'h201a,0); beat(0,'h2018,'h4005,0); result(2);
    launch(0); beat(0,'h1014,'h201a,0); beat(0,'h2018,'h4001,0);
    beat(1,'h2018,'h4009,0); result(0);
    launch(0); beat(0,'h1014,0,0); result(1);
    launch(0); beat(0,'h1014,3,0); result(4);
    launch(0); beat(0,'h1014,'h201a,0); beat(0,'h2018,0,1); result(3);
    launch(1); beat(0,'h1014,'h201a,0); beat(0,'h2018,'h4009,0);
    beat(1,'h2018,'h4019,1); result(3);
    // A probe reads the same descriptors, writes none and reports what it finds.
    probe=1; launch(1); probe=0; beat(0,'h1014,'h2016,0); beat(0,'h2018,'h4001,0);
    if ({wp,modified,second} !== 3'b101) $fatal;
    result(0);
    probe=1; launch(0); probe=0; beat(0,'h1014,0,0); if (second) $fatal; result(1);
    launch(0); reset=1; tick();
    if ({busy,req,done}!==0) $fatal;
    $display("PASS walker"); $finish;
  end
endmodule
