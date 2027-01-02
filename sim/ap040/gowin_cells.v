// The Gowin cells of the AP68040 netlist, for Verilator (docs/m0/ap68040-acceptance.md). Ours, written from the
// behaviour of the vendor's simulation library, which Verilator cannot read; check-netlist040.sh compares the two.
// GW_ is a prefix for that comparison: it is empty in the simulation of the netlist.
`ifndef GW
 `define GW(name) name
`endif
`timescale 1ns/1ps
module `GW(LUT1) (output F, input I0); parameter INIT = 2'h0; wire [1:0] t = INIT; assign F = t[I0]; endmodule
module `GW(LUT2) (output F, input I0, I1); parameter INIT = 4'h0; wire [3:0] t = INIT; assign F = t[{I1, I0}]; endmodule
module `GW(LUT3) (output F, input I0, I1, I2); parameter INIT = 8'h0; wire [7:0] t = INIT;
  assign F = t[{I2, I1, I0}]; endmodule
module `GW(LUT4) (output F, input I0, I1, I2, I3); parameter INIT = 16'h0; wire [15:0] t = INIT;
  assign F = t[{I3, I2, I1, I0}]; endmodule
module `GW(MUX2_LUT5) (output O, input I0, I1, S0); assign O = S0 ? I1 : I0; endmodule
module `GW(MUX2_LUT6) (output O, input I0, I1, S0); assign O = S0 ? I1 : I0; endmodule
module `GW(MUX2_LUT7) (output O, input I0, I1, S0); assign O = S0 ? I1 : I0; endmodule
module `GW(MUX2_LUT8) (output O, input I0, I1, S0); assign O = S0 ? I1 : I0; endmodule
module `GW(INV) (output O, input I); assign O = !I; endmodule
module `GW(GND) (output G); assign G = 1'b0; endmodule
module `GW(VCC) (output V); assign V = 1'b1; endmodule

module `GW(ALU) (output SUM, COUT, input I0, I1, I3, CIN);
  parameter ALU_MODE = 0;
  logic s, c;
  always_comb
    case (ALU_MODE)
      0: begin s = I0 ^ I1; c = I0; end                       // add
      1: begin s = I0 ^ ~I1; c = I0; end                      // subtract
      2: begin s = I3 ? I0 ^ I1 : I0 ^ ~I1; c = I0; end       // add or subtract
      3: begin s = I0 ^ ~I1; c = 1'b1; end                    // not equal
      4: begin s = I0 ^ ~I1; c = I0; end                      // greater or equal
      5: begin s = ~I0 ^ I1; c = I1; end                      // less or equal
      6: begin s = I0; c = 1'b0; end                          // count up
      7: begin s = ~I0; c = 1'b1; end                         // count down
      default: begin s = I3 ? I0 : ~I0; c = I0; end           // count up or down
    endcase
  assign SUM = s ^ CIN;
  assign COUT = s ? CIN : c;
endmodule

// Flip-flops: clock enable with a synchronous set or reset. The netlist has no asynchronous ones and no latches.
module `GW(DFFSE) (output reg Q, input D, CLK, CE, SET); parameter INIT = 1'b1; initial Q = INIT;
  always @(posedge CLK) if (SET) Q <= 1'b1; else if (CE) Q <= D; endmodule
module `GW(DFFRE) (output reg Q, input D, CLK, CE, RESET); parameter INIT = 1'b0; initial Q = INIT;
  always @(posedge CLK) if (RESET) Q <= 1'b0; else if (CE) Q <= D; endmodule

// Distributed RAM: written at the clock edge, read at once.
`define GW_RAM16(NAME, W, PORTS, WA, RA) \
module `GW(NAME) PORTS; \
  reg [W-1:0] mem [0:15]; \
  assign DO = mem[RA]; \
  always @(posedge CLK) if (WRE) mem[WA] <= DI;
`define GW_BITS(W) initial for (int i = 0; i < 16; i++) \
  for (int b = 0; b < W; b++) mem[i][b] = b == 0 ? INIT_0[i] : b == 1 ? INIT_1[i] : b == 2 ? INIT_2[i] : INIT_3[i]; \
endmodule
`define GW_PARAMS parameter INIT_0 = 16'h0, INIT_1 = 16'h0, INIT_2 = 16'h0, INIT_3 = 16'h0;
`GW_RAM16(RAM16SDP1, 1, (output DO, input DI, input [3:0] WAD, RAD, input WRE, CLK), WAD, RAD)
  parameter INIT_0 = 16'h0; initial for (int i = 0; i < 16; i++) mem[i] = INIT_0[i];
endmodule
`GW_RAM16(RAM16SDP2, 2, (output [1:0] DO, input [1:0] DI, input [3:0] WAD, RAD, input WRE, CLK), WAD, RAD)
  `GW_PARAMS
  initial for (int i = 0; i < 16; i++) mem[i] = {INIT_1[i], INIT_0[i]};
endmodule
`GW_RAM16(RAM16SDP4, 4, (output [3:0] DO, input [3:0] DI, input [3:0] WAD, RAD, input WRE, CLK), WAD, RAD)
  `GW_PARAMS
  initial for (int i = 0; i < 16; i++) mem[i] = {INIT_3[i], INIT_2[i], INIT_1[i], INIT_0[i]};
endmodule
`GW_RAM16(RAM16S1, 1, (output DO, input DI, input [3:0] AD, input WRE, CLK), AD, AD)
  parameter INIT_0 = 16'h0; initial for (int i = 0; i < 16; i++) mem[i] = INIT_0[i];
endmodule
`GW_RAM16(RAM16S2, 2, (output [1:0] DO, input [1:0] DI, input [3:0] AD, input WRE, CLK), AD, AD)
  `GW_PARAMS
  initial for (int i = 0; i < 16; i++) mem[i] = {INIT_1[i], INIT_0[i]};
endmodule
`GW_RAM16(RAM16S4, 4, (output [3:0] DO, input [3:0] DI, input [3:0] AD, input WRE, CLK), AD, AD)
  `GW_PARAMS
  initial for (int i = 0; i < 16; i++) mem[i] = {INIT_3[i], INIT_2[i], INIT_1[i], INIT_0[i]};
endmodule

// Pads and the global set and reset of a routed netlist; the models above set their flip-flops from INIT instead.
module `GW(IBUF) (output O, input I); assign O = I; endmodule
module `GW(OBUF) (output O, input I); assign O = I; endmodule
module `GW(GSR) (input GSRI); endmodule

// Block RAM, 16 Kbit. The low bits of an address select bits of the 32-bit word; at widths 16 and 32, AD[1:0] or
// AD[3:0] are byte enables of a write. An output is zero above the width of its port.
`define GW_INIT_RAM \
  parameter INIT_RAM_00 = 256'h0, INIT_RAM_01 = 256'h0, INIT_RAM_02 = 256'h0, INIT_RAM_03 = 256'h0, \
    INIT_RAM_04 = 256'h0, INIT_RAM_05 = 256'h0, INIT_RAM_06 = 256'h0, INIT_RAM_07 = 256'h0, INIT_RAM_08 = 256'h0, \
    INIT_RAM_09 = 256'h0, INIT_RAM_0A = 256'h0, INIT_RAM_0B = 256'h0, INIT_RAM_0C = 256'h0, INIT_RAM_0D = 256'h0, \
    INIT_RAM_0E = 256'h0, INIT_RAM_0F = 256'h0, INIT_RAM_10 = 256'h0, INIT_RAM_11 = 256'h0, INIT_RAM_12 = 256'h0, \
    INIT_RAM_13 = 256'h0, INIT_RAM_14 = 256'h0, INIT_RAM_15 = 256'h0, INIT_RAM_16 = 256'h0, INIT_RAM_17 = 256'h0, \
    INIT_RAM_18 = 256'h0, INIT_RAM_19 = 256'h0, INIT_RAM_1A = 256'h0, INIT_RAM_1B = 256'h0, INIT_RAM_1C = 256'h0, \
    INIT_RAM_1D = 256'h0, INIT_RAM_1E = 256'h0, INIT_RAM_1F = 256'h0, INIT_RAM_20 = 256'h0, INIT_RAM_21 = 256'h0, \
    INIT_RAM_22 = 256'h0, INIT_RAM_23 = 256'h0, INIT_RAM_24 = 256'h0, INIT_RAM_25 = 256'h0, INIT_RAM_26 = 256'h0, \
    INIT_RAM_27 = 256'h0, INIT_RAM_28 = 256'h0, INIT_RAM_29 = 256'h0, INIT_RAM_2A = 256'h0, INIT_RAM_2B = 256'h0, \
    INIT_RAM_2C = 256'h0, INIT_RAM_2D = 256'h0, INIT_RAM_2E = 256'h0, INIT_RAM_2F = 256'h0, INIT_RAM_30 = 256'h0, \
    INIT_RAM_31 = 256'h0, INIT_RAM_32 = 256'h0, INIT_RAM_33 = 256'h0, INIT_RAM_34 = 256'h0, INIT_RAM_35 = 256'h0, \
    INIT_RAM_36 = 256'h0, INIT_RAM_37 = 256'h0, INIT_RAM_38 = 256'h0, INIT_RAM_39 = 256'h0, INIT_RAM_3A = 256'h0, \
    INIT_RAM_3B = 256'h0, INIT_RAM_3C = 256'h0, INIT_RAM_3D = 256'h0, INIT_RAM_3E = 256'h0, INIT_RAM_3F = 256'h0;
`define GW_LOAD(mem) \
  wire [16383:0] init = {INIT_RAM_3F, INIT_RAM_3E, INIT_RAM_3D, INIT_RAM_3C, INIT_RAM_3B, INIT_RAM_3A, INIT_RAM_39, \
    INIT_RAM_38, INIT_RAM_37, INIT_RAM_36, INIT_RAM_35, INIT_RAM_34, INIT_RAM_33, INIT_RAM_32, INIT_RAM_31, \
    INIT_RAM_30, INIT_RAM_2F, INIT_RAM_2E, INIT_RAM_2D, INIT_RAM_2C, INIT_RAM_2B, INIT_RAM_2A, INIT_RAM_29, \
    INIT_RAM_28, INIT_RAM_27, INIT_RAM_26, INIT_RAM_25, INIT_RAM_24, INIT_RAM_23, INIT_RAM_22, INIT_RAM_21, \
    INIT_RAM_20, INIT_RAM_1F, INIT_RAM_1E, INIT_RAM_1D, INIT_RAM_1C, INIT_RAM_1B, INIT_RAM_1A, INIT_RAM_19, \
    INIT_RAM_18, INIT_RAM_17, INIT_RAM_16, INIT_RAM_15, INIT_RAM_14, INIT_RAM_13, INIT_RAM_12, INIT_RAM_11, \
    INIT_RAM_10, INIT_RAM_0F, INIT_RAM_0E, INIT_RAM_0D, INIT_RAM_0C, INIT_RAM_0B, INIT_RAM_0A, INIT_RAM_09, \
    INIT_RAM_08, INIT_RAM_07, INIT_RAM_06, INIT_RAM_05, INIT_RAM_04, INIT_RAM_03, INIT_RAM_02, INIT_RAM_01, \
    INIT_RAM_00}; \
  reg [31:0] mem [0:511]; \
  initial begin #0; for (int i = 0; i < 512; i++) mem[i] = init[32*i +: 32]; end
// the bit of the word where a port of width W starts, and the bits a write changes
`define GW_AT(W, ad) (ad[4:0] & ~5'(W - 1))
`define GW_MASK(W) (32'hFFFFFFFF >> (32 - W))
`define GW_WMASK(W, ad) (W == 32 ? {{8{ad[3]}}, {8{ad[2]}}, {8{ad[1]}}, {8{ad[0]}}} \
  : W == 16 ? {2{{8{ad[1]}}, {8{ad[0]}}}} & (32'h0000FFFF << `GW_AT(W, ad)) : `GW_MASK(W) << `GW_AT(W, ad))
// output registers: the word read (first), and the pipeline register behind it
`define GW_OUT(CLK, RST, CE, OCE, MODE, RD, DO) \
  reg [31:0] DO``_bp = '0, DO``_pl = '0; \
  if (RESET_MODE == "ASYNC") begin : DO``_a \
    always @(posedge CLK or posedge RST) if (RST) begin DO``_bp <= '0; DO``_pl <= '0; end \
      else begin if (OCE) DO``_pl <= DO``_bp; if (CE) DO``_bp <= RD; end \
  end else begin : DO``_s \
    always @(posedge CLK) if (RST) begin DO``_bp <= '0; DO``_pl <= '0; end \
      else begin if (OCE) DO``_pl <= DO``_bp; if (CE) DO``_bp <= RD; end \
  end \
  assign DO = MODE ? DO``_pl : DO``_bp;

module `GW(SDPB) (output [31:0] DO, input [31:0] DI, input [2:0] BLKSELA, BLKSELB, input [13:0] ADA, ADB,
  input CLKA, CLKB, CEA, CEB, OCE, RESET);
  parameter READ_MODE = 1'b0, BIT_WIDTH_0 = 32, BIT_WIDTH_1 = 32, BLK_SEL_0 = 3'b000, BLK_SEL_1 = 3'b000;
  parameter RESET_MODE = "SYNC";
  `GW_INIT_RAM
  `GW_LOAD(mem)
  wire [31:0] wm = `GW_WMASK(BIT_WIDTH_0, ADA);
  always @(posedge CLKA) if (CEA && BLKSELA == BLK_SEL_0)
    mem[ADA[13:5]] <= mem[ADA[13:5]] & ~wm | (DI << `GW_AT(BIT_WIDTH_0, ADA)) & wm;
  wire [31:0] rd = (mem[ADB[13:5]] >> `GW_AT(BIT_WIDTH_1, ADB)) & `GW_MASK(BIT_WIDTH_1);
  `GW_OUT(CLKB, RESET, CEB && BLKSELB == BLK_SEL_1, OCE, READ_MODE, rd, DO)
endmodule

module `GW(DPB) (output [15:0] DOA, DOB, input [15:0] DIA, DIB, input [2:0] BLKSELA, BLKSELB,
  input [13:0] ADA, ADB, input WREA, WREB, CLKA, CLKB, CEA, CEB, OCEA, OCEB, RESETA, RESETB);
  parameter READ_MODE0 = 1'b0, READ_MODE1 = 1'b0, WRITE_MODE0 = 2'b00, WRITE_MODE1 = 2'b00;
  parameter BIT_WIDTH_0 = 16, BIT_WIDTH_1 = 16, BLK_SEL_0 = 3'b000, BLK_SEL_1 = 3'b000, RESET_MODE = "SYNC";
  `GW_INIT_RAM
  `GW_LOAD(mem)
`define GW_PORT(P, W, SEL, WM, CK, EN, OEN, RST, RMODE, DOUT) \
  wire sel``P = EN && BLKSEL``P == SEL; \
  wire [31:0] wm``P = `GW_WMASK(W, AD``P); \
  wire [31:0] new``P = {16'h0, DI``P} << `GW_AT(W, AD``P); \
  always @(posedge CK) if (sel``P && WRE``P) \
    for (int b = 0; b < 32; b++) if (wm``P[b]) mem[AD``P[13:5]][b] <= new``P[b]; \
  wire [31:0] old``P = (mem[AD``P[13:5]] >> `GW_AT(W, AD``P)) & `GW_MASK(W); \
  wire [31:0] thru``P = ((mem[AD``P[13:5]] & ~wm``P | new``P & wm``P) >> `GW_AT(W, AD``P)) & `GW_MASK(W); \
  wire [31:0] rd``P = WRE``P && WM == 2'b01 ? thru``P : old``P; \
  wire [31:0] o``P; \
  `GW_OUT(CK, RST, sel``P && (!WRE``P || WM != 2'b00), OEN, RMODE, rd``P, o``P) \
  assign DOUT = o``P[15:0];
  `GW_PORT(A, BIT_WIDTH_0, BLK_SEL_0, WRITE_MODE0, CLKA, CEA, OCEA, RESETA, READ_MODE0, DOA)
  `GW_PORT(B, BIT_WIDTH_1, BLK_SEL_1, WRITE_MODE1, CLKB, CEB, OCEB, RESETB, READ_MODE1, DOB)
endmodule

module `GW(pROM) (output [31:0] DO, input [13:0] AD, input CLK, CE, OCE, RESET);
  parameter READ_MODE = 1'b0, BIT_WIDTH = 32, RESET_MODE = "SYNC";
  `GW_INIT_RAM
  `GW_LOAD(mem)
  wire [31:0] rd = (mem[AD[13:5]] >> `GW_AT(BIT_WIDTH, AD)) & `GW_MASK(BIT_WIDTH);
  `GW_OUT(CLK, RESET, CE, OCE, READ_MODE, rd, DO)
endmodule

// ROM of 18 Kbit; used at a width of 18 here.
module `GW(pROMX9) (output [35:0] DO, input [13:0] AD, input CLK, CE, OCE, RESET);
  parameter READ_MODE = 1'b0, BIT_WIDTH = 36, RESET_MODE = "SYNC";
  parameter INIT_RAM_00 = 288'h0, INIT_RAM_01 = 288'h0, INIT_RAM_02 = 288'h0, INIT_RAM_03 = 288'h0,
    INIT_RAM_04 = 288'h0, INIT_RAM_05 = 288'h0, INIT_RAM_06 = 288'h0, INIT_RAM_07 = 288'h0,
    INIT_RAM_08 = 288'h0, INIT_RAM_09 = 288'h0, INIT_RAM_0A = 288'h0, INIT_RAM_0B = 288'h0,
    INIT_RAM_0C = 288'h0, INIT_RAM_0D = 288'h0, INIT_RAM_0E = 288'h0, INIT_RAM_0F = 288'h0,
    INIT_RAM_10 = 288'h0, INIT_RAM_11 = 288'h0, INIT_RAM_12 = 288'h0, INIT_RAM_13 = 288'h0,
    INIT_RAM_14 = 288'h0, INIT_RAM_15 = 288'h0, INIT_RAM_16 = 288'h0, INIT_RAM_17 = 288'h0,
    INIT_RAM_18 = 288'h0, INIT_RAM_19 = 288'h0, INIT_RAM_1A = 288'h0, INIT_RAM_1B = 288'h0,
    INIT_RAM_1C = 288'h0, INIT_RAM_1D = 288'h0, INIT_RAM_1E = 288'h0, INIT_RAM_1F = 288'h0,
    INIT_RAM_20 = 288'h0, INIT_RAM_21 = 288'h0, INIT_RAM_22 = 288'h0, INIT_RAM_23 = 288'h0,
    INIT_RAM_24 = 288'h0, INIT_RAM_25 = 288'h0, INIT_RAM_26 = 288'h0, INIT_RAM_27 = 288'h0,
    INIT_RAM_28 = 288'h0, INIT_RAM_29 = 288'h0, INIT_RAM_2A = 288'h0, INIT_RAM_2B = 288'h0,
    INIT_RAM_2C = 288'h0, INIT_RAM_2D = 288'h0, INIT_RAM_2E = 288'h0, INIT_RAM_2F = 288'h0,
    INIT_RAM_30 = 288'h0, INIT_RAM_31 = 288'h0, INIT_RAM_32 = 288'h0, INIT_RAM_33 = 288'h0,
    INIT_RAM_34 = 288'h0, INIT_RAM_35 = 288'h0, INIT_RAM_36 = 288'h0, INIT_RAM_37 = 288'h0,
    INIT_RAM_38 = 288'h0, INIT_RAM_39 = 288'h0, INIT_RAM_3A = 288'h0, INIT_RAM_3B = 288'h0,
    INIT_RAM_3C = 288'h0, INIT_RAM_3D = 288'h0, INIT_RAM_3E = 288'h0, INIT_RAM_3F = 288'h0;
  wire [18431:0] init = {INIT_RAM_3F, INIT_RAM_3E, INIT_RAM_3D, INIT_RAM_3C, INIT_RAM_3B, INIT_RAM_3A, INIT_RAM_39, INIT_RAM_38,
    INIT_RAM_37, INIT_RAM_36, INIT_RAM_35, INIT_RAM_34, INIT_RAM_33, INIT_RAM_32, INIT_RAM_31, INIT_RAM_30,
    INIT_RAM_2F, INIT_RAM_2E, INIT_RAM_2D, INIT_RAM_2C, INIT_RAM_2B, INIT_RAM_2A, INIT_RAM_29, INIT_RAM_28,
    INIT_RAM_27, INIT_RAM_26, INIT_RAM_25, INIT_RAM_24, INIT_RAM_23, INIT_RAM_22, INIT_RAM_21, INIT_RAM_20,
    INIT_RAM_1F, INIT_RAM_1E, INIT_RAM_1D, INIT_RAM_1C, INIT_RAM_1B, INIT_RAM_1A, INIT_RAM_19, INIT_RAM_18,
    INIT_RAM_17, INIT_RAM_16, INIT_RAM_15, INIT_RAM_14, INIT_RAM_13, INIT_RAM_12, INIT_RAM_11, INIT_RAM_10,
    INIT_RAM_0F, INIT_RAM_0E, INIT_RAM_0D, INIT_RAM_0C, INIT_RAM_0B, INIT_RAM_0A, INIT_RAM_09, INIT_RAM_08,
    INIT_RAM_07, INIT_RAM_06, INIT_RAM_05, INIT_RAM_04, INIT_RAM_03, INIT_RAM_02, INIT_RAM_01, INIT_RAM_00};
  reg [35:0] mem [0:511];
  initial begin #0; for (int i = 0; i < 512; i++) mem[i] = init[36*i +: 36]; end
  wire [5:0] at = BIT_WIDTH == 36 ? 6'd0 : BIT_WIDTH == 18 ? (AD[4] ? 6'd18 : 6'd0) : 6'(9 * AD[4:3]);
  wire [35:0] rd = (mem[AD[13:5]] >> at) & (36'hFFFFFFFFF >> (36 - BIT_WIDTH));
  reg [35:0] bp = '0, pl = '0;
  always @(posedge CLK) if (RESET) begin bp <= '0; pl <= '0; end else begin if (OCE) pl <= bp; if (CE) bp <= rd; end
  assign DO = READ_MODE ? pl : bp;
endmodule

// Multipliers, signed. A, B and the product may each be registered; the netlist uses no pre-adder and no P register.
`define GW_SEL(NAME, V) (NAME == V)
`define GW_REG(Q, D, W, CK, CEN, RST) \
  reg [W-1:0] Q``_r = '0; \
  always @(posedge (CK == "CLK1" ? CLK[1] : CLK[0])) \
    if (RESET[RST == "RESET1"]) Q``_r <= '0; else if (CE[CEN == "CE1"]) Q``_r <= D; \
  wire [W-1:0] Q = CK == "BYPASS" ? D : Q``_r;

module `GW(MULT12X12) (output [23:0] DOUT, input [11:0] A, B, input [1:0] CLK, CE, RESET);
  parameter AREG_CLK = "BYPASS", AREG_CE = "CE0", AREG_RESET = "RESET0", BREG_CLK = "BYPASS", BREG_CE = "CE0",
    BREG_RESET = "RESET0", PREG_CLK = "BYPASS", PREG_CE = "CE0", PREG_RESET = "RESET0", OREG_CLK = "BYPASS",
    OREG_CE = "CE0", OREG_RESET = "RESET0", MULT_RESET_MODE = "SYNC";
  initial if (PREG_CLK != "BYPASS" || MULT_RESET_MODE != "SYNC") $fatal(1, "MULT12X12: a mode without a model");
  `GW_REG(a, A, 12, AREG_CLK, AREG_CE, AREG_RESET)
  `GW_REG(b, B, 12, BREG_CLK, BREG_CE, BREG_RESET)
  wire [23:0] product = $signed(a) * $signed(b);
  `GW_REG(o, product, 24, OREG_CLK, OREG_CE, OREG_RESET)
  assign DOUT = o;
endmodule

module `GW(MULT27X36) (output [62:0] DOUT, input [26:0] A, input [35:0] B, input [25:0] D, input PSEL, PADDSUB,
  input [1:0] CLK, CE, RESET);
  parameter AREG_CLK = "BYPASS", AREG_CE = "CE0", AREG_RESET = "RESET0", BREG_CLK = "BYPASS", BREG_CE = "CE0",
    BREG_RESET = "RESET0", DREG_CLK = "BYPASS", DREG_CE = "CE0", DREG_RESET = "RESET0",
    PADDSUB_IREG_CLK = "BYPASS", PADDSUB_IREG_CE = "CE0", PADDSUB_IREG_RESET = "RESET0", PREG_CLK = "BYPASS",
    PREG_CE = "CE0", PREG_RESET = "RESET0", PSEL_IREG_CLK = "BYPASS", PSEL_IREG_CE = "CE0",
    PSEL_IREG_RESET = "RESET0", OREG_CLK = "BYPASS", OREG_CE = "CE0", OREG_RESET = "RESET0",
    MULT_RESET_MODE = "SYNC", DYN_P_SEL = "FALSE", P_SEL = 1'b0, DYN_P_ADDSUB = "FALSE", P_ADDSUB = 1'b0;
  initial if (PREG_CLK != "BYPASS" || MULT_RESET_MODE != "SYNC" || DYN_P_SEL != "FALSE" || P_SEL != 1'b0)
    $fatal(1, "MULT27X36: a mode without a model");
  `GW_REG(a, A, 27, AREG_CLK, AREG_CE, AREG_RESET)
  `GW_REG(b, B, 36, BREG_CLK, BREG_CE, BREG_RESET)
  // without the pre-adder the multiplicand is all of A, signed
  wire [62:0] product = 63'($signed(a)) * 63'($signed(b));
  `GW_REG(o, product, 63, OREG_CLK, OREG_CE, OREG_RESET)
  assign DOUT = o;
endmodule
