module tb_cpu_link;
  logic clk=0; logic [7:0] inputs; wire reset,ack,cmd;
  wire [1:0] ls; logic [1:0] lanes;
  wire [2:0] fc; assign {reset,ack,cmd,ls,fc}=inputs;
  logic [31:0] va, tc, tt0, tt1;
  logic [63:0] crp;
  logic [3:0] command;
  wire [2:0] cmd_op=command[2:0];
  wire in_exception=command[3];
  wire double_halt, mmusr_we;
  wire [15:0] mmusr;
  // These suites use one root and no bus errors, PTEST or TAS.
  wire berr=0, rmw=0, cmd_areg=0;
  wire [2:0] cmd_fc=0, cmd_level=0;
  wire [63:0] srp=0;
  logic [15:0] wd; wire [15:0] rd;
  wire [31:0] pa;
  wire [15:0] data;
  wire [1:0] ps, strobes;
  wire stall, failed, fault;
  logic [16:0] reply;
  wire fault_ack = reply[16];
  assign rd = reply[15:0];
  tg68_bridge dut(.*);
  integer rx,tx,n;
  initial begin
    rx=$fopen("cpu.tx","r");
    tx=$fopen("cpu.rx","w");
    forever begin
      n=$fscanf(rx,"%h %h %h %b %h %h %h %h %h",
        inputs,va,lanes,wd,tc,crp,tt0,tt1,command);
      if (n!=9) $finish;
      #1;
      if (dut.req && ack && !dut.we) $display("descriptor %h",pa);
      if (double_halt) $display("double halt");
      if (failed===1) $fatal(1,"bridge fault %h",va);
      $fdisplay(tx,"%08h %016b %02h",reset ? 32'b0 : pa,!reset && ps==3 ? data : 16'b0,reset ? 6'b000111 : {fault,stall,ps,strobes});
      $fflush(tx);
      n=$fscanf(rx,"%h",reply);
      if (n!=1) $finish;
      if (fault && !reply[16]) $display("held fault %h",va);
      if (fault && reply[16]) $display("fault ack %h",va);
      #1 clk=1; #1 clk=0;
    end
  end
endmodule
