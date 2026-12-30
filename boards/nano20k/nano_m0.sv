module nano_status(
  input logic clk, reset_n, passed, failed,
  output logic [3:0] status_n
);
  logic [10:0] age;
  // One-hot {timeout, failure, pass, running}, inverted for the LEDs.
  always_ff @(posedge clk) begin
    if (!reset_n) begin
      age <= 0;
      status_n <= 4'b1110;
    end else if (!status_n[0]) begin
      if (failed) status_n <= 4'b1011;
      else if (passed) status_n <= 4'b1101;
      else if (&age) status_n <= 4'b0111;
      else age <= age + 1'b1;
    end
  end
endmodule

module nano_m0 #(parameter integer HEARTBEAT_BIT=24) (
  input logic clk,
  output logic [5:0] led_n
);
  logic [HEARTBEAT_BIT:0] ticks = 0;
  logic [5:0] startup = 0;
  wire reset_n = startup[5];
  wire passed, failed;
  wire [3:0] status_n;
  always_ff @(posedge clk) begin
    ticks <= ticks + 1'b1;
    if (!reset_n) startup <= startup + 1'b1;
  end
  m0_probe probe(.clk(clk), .reset_n(reset_n), .external_data(16'h4e71),
                 .trace(), .passed(passed), .failed(failed));
  nano_status status(.clk(clk), .reset_n(reset_n), .passed(passed),
                     .failed(failed), .status_n(status_n));
  assign led_n = {reset_n ? status_n : 4'hf, !reset_n, !ticks[HEARTBEAT_BIT]};
endmodule
