module tb_config;
  logic clk=0, reset=1, we=0, fd=0, status_we=0;
  logic [4:0] sel;
  logic [63:0] wdata;
  logic [15:0] status_in='h1234;
  wire [63:0] rdata, srp, crp;
  wire [31:0] tc, tt0, tt1;
  wire [15:0] mmusr;
  wire flush;
  logic [31:0] va=32'haf123456;
  logic [2:0] fc=5;
  logic wr=0, rmw=0;
  wire [1:0] hit;
  wire ci;
  mmu_registers regs(.*);
  transparent_translation matcher(.*);
  always #5 clk=~clk;

  task automatic put(input [4:0] id, input [63:0] value, input logic invalidate);
    sel=id; wdata=value; we=1; #1;
    if (flush!==invalidate) $fatal(1,"flush %h",id);
    @(posedge clk); #1; we=0;
  endtask
  task automatic get(input [4:0] id, input [63:0] value);
    sel=id; #1;
    if (rdata!==value || flush!==0) $fatal(1,"read %h = %h",id,rdata);
  endtask
  task automatic check(input [2:0] expected);
    #1;
    if ({ci,hit}!==expected) $fatal(1,"got %b expected %b",{ci,hit},expected);
  endtask
  initial begin
    @(posedge clk); #1; reset=0; check(0);
    put('h12,64'h7fff000200001000,1);
    fd=1; put('h13,64'h7fff000200002000,0); fd=0;
    put('h10,64'hffffffff80c0aa00,1);
    put('h18,'h1beef,0); get('h18,'hbeef);
    status_we=1; put('h18,0,0); status_we=0; get('h18,'h1234);
    put('h1f,1,0); get('h1f,0);
    put(2,32'ha00f8614,1); check(5); // read, ignore FC[2]
    fc=1; check(5); fc=2; check(0); fc=5;
    va[31:24]='hbf; check(0); va[31:24]='haf;
    wr=1; check(0); wr=0; rmw=1; check(0);
    put(3,32'haf008150,1); check(2);
    rmw=0; check(7); wr=1; check(2);
    put(2,32'haf008407,1); check(7);
    fc=7; check(0);
    get(2,32'haf008407); get(3,32'haf008150);
    get('h10,32'h80c0aa00);
    get('h12,64'h7fff000200001000); get('h13,64'h7fff000200002000);
    reset=1; put(2,1,0);
    if ({tt0,tt1,srp,crp,tc,mmusr} !== 0) $fatal;
    $display("PASS config"); $finish;
  end
endmodule
