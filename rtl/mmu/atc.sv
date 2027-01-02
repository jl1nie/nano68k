// 4 KiB translation cache. See docs/m0/atc.md for controller obligations.
module atc (
  input logic clk, reset, flush, flush_slot, fill, lookup, wr,  // flush_slot: only va's slot
  input logic [31:0] va,
  input logic [2:0] fc,
  input logic [19:0] ppn,
  input logic wp, modified, ci,
  output logic response, hit, allow, violation, update_m, pa_ci,
  output logic [31:0] pa
);
  wire [5:0] slot = va[17:12];
  wire [16:0] tag = {va[31:18],fc};
  logic [63:0] valid;
  logic [39:0] entries [0:63];
  logic [39:0] entry_q;
  logic [16:0] tag_q;
  logic [11:0] offset_q;
  logic valid_q, wr_q;
  wire [16:0] cached_tag;
  wire [19:0] cached_ppn;
  wire cached_wp, cached_m, cached_ci;
  assign {cached_tag,cached_ppn,cached_wp,cached_m,cached_ci} = entry_q;

  // Single synchronous port. Only validity needs reset.
  always_ff @(posedge clk) begin
    if (fill && !reset && !flush)
      entries[slot] <= {tag,ppn,wp,modified,ci};
    else
      entry_q <= entries[slot];
  end

  always_ff @(posedge clk) begin
    if (reset || flush)
      valid <= 64'b0;
    else if (flush_slot)
      valid[slot] <= 1'b0;
    else if (fill)
      valid[slot] <= 1'b1;
    response <= lookup && !fill && !reset && !flush && !flush_slot;
    valid_q <= valid[slot];
    tag_q <= tag;
    offset_q <= va[11:0];
    wr_q <= wr;
  end

  assign hit = response && valid_q && (cached_tag == tag_q);
  assign violation = hit && wr_q && cached_wp;
  assign update_m = hit && wr_q && !cached_wp && !cached_m;
  assign allow = hit && !violation && !update_m;
  assign pa_ci = allow && cached_ci;
  assign pa = allow ? {cached_ppn,offset_q} : 32'b0;
endmodule
