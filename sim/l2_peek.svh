  // Read and write RAM as a coherent master would, without time: first L2 (instance l2_c), then mem. Only while L2 is idle.
  `define BANK(b) {l2_c.g_bank[b].g_byte[3].ram[ba_], l2_c.g_bank[b].g_byte[2].ram[ba_], l2_c.g_bank[b].g_byte[1].ram[ba_], l2_c.g_bank[b].g_byte[0].ram[ba_]}
  function automatic int l2way(logic [31:0] x);
    for (int w = 0; w < 4; w++)
      if (l2_c.tag_ram[w][x[14:5]].valid[x[4]] && l2_c.tag_ram[w][x[14:5]].tag == x[26:15]) return w;
    return -1;
  endfunction
  function automatic logic [31:0] ramword(logic [31:0] x);
    automatic int w = l2way(x); automatic logic [12:0] ba_ = {x[14:4], 2'(w)};
    if (w < 0) return mem[x[31:2]];
    case (2'(w) + x[3:2]) 2'd0: return `BANK(0); 2'd1: return `BANK(1); 2'd2: return `BANK(2); default: return `BANK(3); endcase
  endfunction
  function automatic void ramput(logic [31:0] x, logic [31:0] v);
    automatic int w = l2way(x); automatic logic [12:0] ba_ = {x[14:4], 2'(w)};
    mem[x[31:2]] = v;                               // a dirty line is written back later, with the same data
    if (w >= 0) case (2'(w) + x[3:2]) 2'd0: `BANK(0) = v; 2'd1: `BANK(1) = v; 2'd2: `BANK(2) = v; default: `BANK(3) = v; endcase
  endfunction
