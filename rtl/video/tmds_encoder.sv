// DVI 1.0 TMDS encoder, two clocks of latency. q[0] is sent first.
module tmds_encoder(
  input logic clk, reset, de, input logic [1:0] ctl, input logic [7:0] data,
  output logic [9:0] q
);
  localparam int LATENCY = 2;
  logic [8:0] m, m_next;
  logic de1; logic [1:0] ctl1;
  logic signed [4:0] disparity, balance;   // balance: ones minus zeros, halved
  logic [3:0] ones_in, ones_m;
  logic invert;

  always_comb begin
    ones_in = 0;
    for (int i = 0; i < 8; i++) ones_in = ones_in + 4'(data[i]);
    m_next[0] = data[0];
    m_next[8] = !(ones_in > 4 || (ones_in == 4 && !data[0]));
    for (int i = 1; i < 8; i++) m_next[i] = m_next[i-1] ^ data[i] ^ !m_next[8];
    ones_m = 0;
    for (int i = 0; i < 8; i++) ones_m = ones_m + 4'(m[i]);
    balance = $signed({1'b0, ones_m}) - 5'sd4;
    if (disparity == 0 || balance == 0) invert = !m[8];
    else invert = (disparity > 0) == (balance > 0);
  end

  // disparity is half the running sum of ones minus zeros.
  always_ff @(posedge clk) begin
    m <= m_next; de1 <= de; ctl1 <= ctl;
    if (reset || !de1) begin
      disparity <= 0;
      case (ctl1)
        2'd0: q <= 10'b1101010100;
        2'd1: q <= 10'b0010101011;
        2'd2: q <= 10'b0101010100;
        2'd3: q <= 10'b1010101011;
      endcase
    end else begin
      q <= {invert, m[8], m[7:0] ^ {8{invert}}};
      disparity <= disparity + (invert ? -balance : balance)
                   + (invert == m[8] ? (invert ? 5'sd1 : -5'sd1) : 5'sd0);
    end
  end
endmodule
