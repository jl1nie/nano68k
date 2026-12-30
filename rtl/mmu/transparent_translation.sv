module transparent_translation (
  input logic [31:0] va, tt0, tt1,
  input logic [2:0] fc,
  input logic wr, rmw,
  output logic [1:0] hit,
  output logic ci
);
  wire [31:0] region [0:1];
  assign region[0] = tt0;
  assign region[1] = tt1;

  for (genvar i=0; i<2; i++) begin : compare
    wire [31:0] cfg = region[i];
    wire [10:0] mask = {cfg[23:16],cfg[2:0]};
    wire [10:0] key = {cfg[31:24],cfg[6:4]};
    wire direction_ok = cfg[8] || (!rmw && (cfg[9] != wr));
    assign hit[i] = cfg[15] && fc != 3'b111 && direction_ok &&
                    (({va[31:24],fc} | mask) == (key | mask));
  end
  assign ci = |(hit & {tt1[10],tt0[10]});
endmodule
