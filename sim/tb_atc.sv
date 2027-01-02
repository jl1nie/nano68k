module tb_atc;
  logic clk=0, reset=1, flush=0, flush_slot=0, fill=0, lookup=1, wr=0;
  logic [31:0] va=32'h1300;
  logic [2:0] fc=1;
  logic [19:0] ppn=4;
  logic wp=0, modified=0;
  wire response, hit, allow, violation, update_m;
  wire [31:0] pa;
  logic ci=0;
  wire pa_ci;
  atc dut(.*);
  always #5 clk = ~clk;

  localparam [4:0] IDLE=0, MISS=5'b10000, OK=5'b11100,
                   DENY=5'b11010, CLEAN=5'b11001;
  task automatic check(input [4:0] expected, input [31:0] address);
    @(posedge clk);
    #1;
    if ({response,hit,allow,violation,update_m,pa} !== {expected,address})
      $fatal(1,"va=%h fc=%d result=%b pa=%h expected=%b %h",va,fc,
             {response,hit,allow,violation,update_m},pa,expected,address);
  endtask

  initial begin
    check(IDLE,0);
    reset=0; check(MISS,0);
    fill=1; check(IDLE,0);
    fill=0; check(OK,'h4300);
    va='h1fff; check(OK,'h4fff);
    fc=5; check(MISS,0);
    fc=2; check(MISS,0);
    fc=1; wr=1; check(CLEAN,0);
    wp=1; fill=1; check(IDLE,0);
    fill=0; check(DENY,0);
    wr=0; check(OK,'h4fff);
    va='h41000; check(MISS,0);
    fill=1; wp=0; modified=1; ppn='habcde; check(IDLE,0);
    fill=0; wr=1; check(OK,32'habcde000);
    va='h1000; check(MISS,0);
    flush=1; fill=1; check(IDLE,0);
    flush=0; fill=0; check(MISS,0);
    va='h41000; check(MISS,0);
    for (int i=0;i<64;i++) begin
      fill=1; va=i<<12; ppn=20'(i+1); check(IDLE,0);
    end
    fill=0;
    for (int i=0;i<64;i++) begin
      va=i<<12; check(OK,(i+1)<<12);
    end
    va='h5123; flush_slot=1; check(IDLE,0); flush_slot=0; check(MISS,0);  // one page only
    va='h4000; check(OK,'h5000); va='h6000; check(OK,'h7000);
    lookup=0; check(IDLE,0);
    reset=1; check(IDLE,0);
    reset=0; lookup=1; check(MISS,0);
    $display("PASS ATC");
    $finish;
  end
endmodule
