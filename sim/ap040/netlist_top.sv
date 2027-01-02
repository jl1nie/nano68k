// The CPU alone, as check-netlist040.sh builds it: ap68040 with the constants that m138k_system ties to its inputs.
// bclk_en, cdis_n and mdis_n stay pins so that the bench can use them (2:1 bus). Never part of a bitstream.
module netlist_top (
  input  logic        clk, bclk_en, rsti_n, ta_n, tea_n, tci_n, tbi_n, avec_n, cdis_n, mdis_n,
  input  logic [2:0]  ipl_n,
  input  logic [31:0] d_i,
  output logic [31:0] a_o, d_o,
  output logic [1:0]  siz, tt,
  output logic [2:0]  tm,
  output logic        d_oe, rw_n, ts_n, lock_n, locke_n, rsto_n, dbg_halted
);
  ap68040 cpu(.clk, .bclk_en, .rsti_n, .a_i('1), .ts_n_i(1'b1), .rw_n_i(1'b1), .siz_i('0), .tt_i('0), .sc('0),
    .d_i, .ta_n, .tea_n, .tci_n, .tbi_n, .ipl_n, .avec_n, .bg_n(1'b0), .bb_n_i(1'b1), .cdis_n, .mdis_n,
    .a_o, .a_oe(), .mi_n(), .ta_n_o(), .ta_oe(), .d_o, .d_oe, .rw_n, .siz, .tt, .tm, .tln(), .upa(), .ciout_n(),
    .lock_n, .locke_n, .ts_n, .tip_n(), .br_n(), .bb_n_o(), .bb_oe(), .rsto_n, .ipend_n(), .pst(), .dbg_pc(),
    .dbg_retire(), .dbg_rinfo(), .dbg_xgo(), .dbg_xvec(), .dbg_xpc(), .dbg_hfgo(), .dbg_hfld(), .dbg_hfa(), .dbg_hff(),
    .dbg_hfpc(), .dbg_ev(), .dbg_evpc(), .dbg_halted);
endmodule
