module tb_nano;
  logic clk=0;
  always #5 clk=~clk;
  wire [5:0] led_n;
  nano_m0 #(.HEARTBEAT_BIT(5)) dut(.*);
  logic reset_n=0, passed=0, failed=0;
  wire [3:0] status_n;
  nano_status monitor(.*);
  initial begin
    repeat(31) @(negedge clk);
    if (led_n!==6'b111111) $fatal(1,"startup");
    @(negedge clk);
    if (led_n!==6'b111000) $fatal(1,"running");
    reset_n=1; failed=1;
    @(negedge clk);
    failed=0; passed=1;
    @(negedge clk);
    if (status_n!==4'b1011) $fatal(1,"failure latch");
    reset_n=0; passed=0;
    @(negedge clk);
    reset_n=1;
    repeat(2047) @(negedge clk);
    if (status_n!==4'b1110) $fatal(1,"early timeout");
    @(negedge clk);
    passed=1;
    @(negedge clk);
    if (status_n!==4'b0111) $fatal(1,"timeout latch");
    if (led_n!==6'b111100 && led_n!==6'b110100) $fatal(1,"CPU result %b",led_n);
    $display("PASS Nano 20K LEDs");
    $finish;
  end
endmodule
