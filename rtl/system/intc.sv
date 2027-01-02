// Six interrupt controllers, one per CPU level. Registers: docs/system/m138k-devices.md
module intc (
  input  logic        clk, reset, go, we,           // go: one clock per access
  input  logic [2:0]  n,                            // controller 0 to 5 is level 1 to 6
  input  logic [4:2]  a,
  input  logic [31:0] d,
  output logic [31:0] q,
  input  logic [31:0] irq [1:6],                    // levels: held until the device is served
  output logic [2:0]  ipl_n
);
  logic [31:0] enable [1:6], active [1:6]; logic [2:0] level;
  wire [2:0] c = n + 3'd1;
  always_comb begin
    level = 0;
    for (int i = 1; i <= 6; i++) begin active[i] = irq[i] & enable[i]; if (active[i] != 0) level = 3'(i); end
    q = 0;
    if (n < 6) case (a)
      0: for (int i = 0; i < 32; i++) q += 32'(active[c][i]);
      1: q = active[c];
      default: ;
    endcase
  end
  always_ff @(posedge clk) begin
    ipl_n <= ~level;
    for (int i = 1; i <= 6; i++)
      if (reset) enable[i] <= 0;
      else if (go && we && c == 3'(i)) case (a)
        2: enable[i] <= 0;
        3: enable[i] <= enable[i] & ~d;
        4: enable[i] <= enable[i] | d;
        default: ;
      endcase
  end
endmodule
