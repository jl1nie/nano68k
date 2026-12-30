module tb_probe;
  logic clk=0, reset_n=0;
  wire passed, failed;
  wire [15:0] trace;
  m0_probe dut(.*, .external_data(16'h4e71));
  always #5 clk=~clk;
  initial begin
    repeat(8) @(negedge clk);
    reset_n=1;
    repeat(2000) begin
      @(negedge clk);
      if (failed) $fatal(1,"unexpected write");
      if (passed) begin
        $display("PASS probe");
        $finish;
      end
    end
    $fatal(1,"probe timeout addr=%h",dut.addr);
  end
endmodule
