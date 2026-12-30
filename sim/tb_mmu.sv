module tb_mmu;
  logic clk=0, reset=1, valid=0, wr=0, rmw=0, probe=0, cfg_we=0, flush=0, flush_slot=0;
  logic [31:0] va;
  logic [2:0] fc=1;
  logic [4:0] sel;
  logic [63:0] wdata;
  wire [63:0] rdata;
  wire ready, cfg_ready, done, ci, req, we;
  wire [31:0] pa, addr, desc_out;
  wire [2:0] status;
  wire [15:0] mmusr;
  logic ack=0, err=0;
  logic [31:0] desc_in;
  mmu030 dut(.*);
  always #5 clk=~clk;
  initial #10000 $fatal(1,"timeout");
  task automatic tick;
    @(posedge clk); #1;
  endtask
  task automatic put(input [4:0] id, input [63:0] data);
    cfg_we=1; sel=id; wdata=data; #1;
    if (!cfg_ready || ready) $fatal;
    tick(); cfg_we=0; #1;
    if (rdata!==data) $fatal;
  endtask
  task automatic launch(input logic write_intent);
    va='h1300; valid=1; wr=write_intent; #1;
    if (ready!==1) $fatal;
    tick(); valid=0; va=0; wr=0;
  endtask
  task automatic beat(input [31:0] a,d, input logic store,fail);
    while (!req && !done) tick();
    repeat (2) begin
      if ({req,we,addr,cfg_ready,ready} !== {1'b1,store,a,2'b00}) $fatal;
      if (store && desc_out!==d) $fatal;
      tick();
    end
    ack=1; err=fail; desc_in=d; tick(); ack=0; err=0;
  endtask
  task automatic expect_result(input [31:0] p,input logic inhibit,input [2:0] code);
    while (!done) begin
      if (req || ready || cfg_ready) $fatal;
      tick();
    end
    if ({req,pa,ci,status} !== {1'b0,p,inhibit,code})
      $fatal(1,"unexpected %h ci=%b status=%d",pa,ci,status);
    tick();
    if (done || !ready) $fatal;
  endtask
  task automatic invalidate;
    flush=1; tick(); flush=0;
  endtask
  initial begin
    tick(); reset=0;
    launch(0); expect_result('h1300,0,0);
    put(16,'h80c0aa00);
    launch(0); expect_result(0,0,4);
    put(19,64'h7fff000200001000);
    launch(0); beat('h1000,'h200a,0,0); beat('h2004,'h4049,0,0);
    expect_result('h4300,1,0);
    launch(0); expect_result('h4300,1,0);
    launch(1); beat('h1000,'h200a,0,0); beat('h2004,'h4049,0,0);
    beat('h2004,'h4059,1,1); expect_result(0,0,3);
    launch(1); beat('h1000,'h200a,0,0); beat('h2004,'h4049,0,0);
    beat('h2004,'h4059,1,0); expect_result('h4300,1,0);
    launch(1); expect_result('h4300,1,0);
    invalidate();
    launch(0); beat('h1000,0,0,1); expect_result(0,0,3);
    launch(0); beat('h1000,'h200a,0,0); beat('h2004,'h500d,0,0);
    expect_result('h5300,0,0);
    launch(1); expect_result(0,0,2);
    put(19,64'h7fff000200003000);
    launch(0); beat('h3000,0,0,0); expect_result(0,0,1);
    put(19,64'h7fff000200001000);
    put(2,'h8510); launch(1); expect_result('h1300,1,0);
    put(2,0); launch(0); beat('h1000,0,0,0); expect_result(0,0,1);
    // Own root for the supervisor; bit 9 of it is ignored.
    put(18,64'h8000020200005000); put(19,64'h8000000200006000); put(16,'h82c0aa00);
    fc=5; launch(0); beat('h5000,'h200a,0,0); beat('h2004,'h7019,0,0); expect_result('h7300,0,0);
    fc=1; launch(0); beat('h6000,'h200a,0,0); beat('h2004,'h8009,0,0); expect_result('h8300,0,0);
    // Both share a slot of the ATC; the tag keeps them apart.
    fc=5; launch(0); beat('h5000,'h200a,0,0); beat('h2004,'h7019,0,0); expect_result('h7300,0,0);
    // The read of a read-modify-write needs write permission and sets M.
    fc=1; rmw=1; launch(0); rmw=0; beat('h6000,'h200a,0,0); beat('h2004,'h8009,0,0);
    beat('h2004,'h8019,1,0); expect_result('h8300,0,0);
    put(2,'h8710); rmw=1; launch(0); rmw=0; expect_result('h1300,1,0);  // TT with RWM matches
    put(2,'h8610); rmw=1; launch(0); rmw=0;                              // read-only TT does not
    beat('h6000,'h200a,0,0); beat('h2004,'h800d,0,0); expect_result(0,0,2);
    // Flushing one page takes the address on the port, not that of the last access.
    put(2,0); rmw=0; va='h1300;
    launch(0); beat('h6000,'h200a,0,0); beat('h2004,'h8009,0,0); expect_result('h8300,0,0);
    va='h5000; flush_slot=1; tick(); flush_slot=0;
    launch(0); expect_result('h8300,0,0);
    va='h1000; flush_slot=1; tick(); flush_slot=0;
    launch(0); beat('h6000,'h200a,0,0); beat('h2004,'h8009,0,0); expect_result('h8300,0,0);
    // PTEST ignores TT and the ATC and changes neither.
    put(2,'h8710);
    probe=1; launch(0); probe=0; beat('h6000,'h200e,0,0); beat('h2004,'h8011,0,0);
    while (!done) tick();
    if (status!==0 || mmusr!=='h0a02) $fatal(1,"mmusr %h",mmusr);
    tick();
    put(2,0); put(19,64'h0005000200006000); launch(0); expect_result(0,0,4);
    put(16,'h80000000); launch(0); expect_result(0,0,4);
    fc=7; launch(0); expect_result('h1300,0,0);
    $display("PASS MMU integration"); $finish;
  end
endmodule
