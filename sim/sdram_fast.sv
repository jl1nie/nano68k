// Clock-level SDRAM model for the Verilator system test. It has the ports of
// sdram_board but checks only bank state; tb_sdram checks timing and pin delays.
`timescale 1ns/1ps
module sdram_fast(
  input logic clk, cke, cs_n, ras_n, cas_n, we_n, input logic [3:0] dqm, input logic [1:0] ba,
  input logic [10:0] a, input logic [31:0] dq_o, dq_oe, output logic [31:0] dq_i
);
  logic [31:0] mem [0:2097151];
  logic [3:0] open=0; logic [10:0] row [0:3];
  logic [31:0] q; logic v=0;
  logic stuck=0;                           // fault injection: bit 5 of the upper half
  wire [20:0] at = {row[ba], ba, a[7:0]};
  // Data is on the bus only for the clock in which the controller must take it.
  always @(posedge clk) begin
    v <= 0; dq_i <= v ? q : 32'hdeadbeef;
    if (cke && !cs_n) case ({ras_n, cas_n, we_n})
      3'b011: begin if (open[ba]) $fatal(1,"bank already open"); open[ba] <= 1; row[ba] <= a; end
      3'b101: begin if (!open[ba]) $fatal(1,"read of a closed bank"); q <= mem[at] ^ {26'b0, stuck && at[20], 5'b0}; v <= 1; end
      3'b100: begin
        if (!open[ba] || !(&dq_oe)) $fatal(1,"bad write");
        for (int i=0;i<4;i++) if (!dqm[i]) mem[at][8*i +: 8] <= dq_o[8*i +: 8];
      end
      3'b010: if (a[10]) open <= 0; else open[ba] <= 0;
      3'b001: if (open != 0) $fatal(1,"refresh with an open bank");
      default: ;
    endcase
  end
endmodule
