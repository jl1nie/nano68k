// Decoded, privileged register port. See docs/m0/config.md.
module mmu_registers (
  input logic clk, reset, we, fd, status_we,
  input logic [4:0] sel,
  input logic [63:0] wdata,
  input logic [15:0] status_in,
  output logic [63:0] rdata, srp, crp,
  output logic [31:0] tc, tt0, tt1,
  output logic [15:0] mmusr,
  output logic flush
);
  localparam logic [4:0] TT0=2, TT1=3, TC=16, SRP=18, CRP=19, MMUSR=24;
  always_comb begin
    flush = we && !fd && !reset;
    case (sel)
      TT0: rdata = {32'b0,tt0};
      TT1: rdata = {32'b0,tt1};
      TC:  rdata = {32'b0,tc};
      SRP: rdata = srp;
      CRP: rdata = crp;
      MMUSR: begin
        rdata = {48'b0,mmusr};
        flush = 0;
      end
      default: begin
        rdata = 0;
        flush = 0;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      tt0 <= 0;
      tt1 <= 0;
      tc <= 0;
      srp <= 0;
      crp <= 0;
      mmusr <= 0;
    end else begin
      if (we) case (sel)
        TT0: tt0 <= wdata[31:0];
        TT1: tt1 <= wdata[31:0];
        TC:  tc <= wdata[31:0];
        SRP: srp <= wdata;
        CRP: crp <= wdata;
        default: ;
      endcase
      if (status_we) mmusr <= status_in;
      else if (we && sel == MMUSR) mmusr <= wdata[15:0];
    end
  end
endmodule
