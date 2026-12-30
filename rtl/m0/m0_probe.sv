module m0_probe(
  input logic clk, reset_n,
  input logic [15:0] external_data,
  output logic [15:0] trace,
  output logic passed, failed
);
  wire [31:0] addr;
  wire [15:0] wr;
  wire [1:0] bus_state;
  wire nw, uds, lds;
  logic [15:0] rd, fallback;
  logic walked, first;

  TG68KdotC_Kernel cpu (
    .clk(clk), .nReset(reset_n), .clkena_in(1'b1), .data_in(rd),
    .IPL(3'b111), .IPL_autovector(1'b1), .berr(1'b0),
    .CPU(2'b11), .CPU030(1'b1), .EC030(1'b0),
    .s21_en(1'b0), .long_ack(1'b0), .data_in_hi(16'b0),
    .addr_out(addr), .data_write(wr), .busstate(bus_state),
    .nWr(nw), .nUDS(uds), .nLDS(lds));

  always_comb begin
    case (addr)
      'h0,'h4,'hfc,'h104,'h10c,'h214,'h1000,'h2000,'h2004: rd=0;
      'h2,'h216: rd='h1000;
      'h6: rd='hf8;
      'hf8,'h100,'h108: rd='hf039;
      'hfa: rd='h4c00;
      'hfe: rd='h210;
      'h102: rd='h4000;
      'h106: rd='h200;
      'h10a: rd='h4200;
      'h10e: rd='h1300;
      'h110: rd='h60fe;
      'h200: rd='h80c0;
      'h202: rd='haa00;
      'h210: rd='h7fff;
      'h212: rd=2;
      'h1002: rd='h200a;
      'h2002: rd='h0019;
      'h2006: rd='h4019;
      default: rd=fallback;
    endcase
  end

  always_ff @(posedge clk) begin
    fallback <= external_data;
    if (!reset_n) begin
      walked<=0; first<=0; passed<=0; failed<=0; trace<=0;
    end else begin
      if (bus_state!=1)
        trace <= {trace[14:0],trace[15]} ^ addr[31:16] ^ addr[15:0] ^
                 (bus_state==3 ? wr : rd);
      if (bus_state==2 && addr=='h2004) walked<=1;
      if (bus_state==3 && !passed && !failed) begin
        if (!walked || nw || uds || lds) failed<=1;
        else if (!first && addr=='h4300 && wr=='h80c0) first<=1;
        else if (first && addr=='h4302 && wr=='haa00) passed<=1;
        else failed<=1;
      end
    end
  end
endmodule
