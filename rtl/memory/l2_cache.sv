// 128 KiB second-level cache of the 138K: 4 ways, 1024 sets, 32-byte lines in two halves, copyback.
// Contract: docs/memory/l2.md. Word w of a half line of way v is in bank (w + v) mod 4, so one word of all ways, or
// one half line of one way, is read in one clock.
module l2_cache (
  input  logic         clk, rst_n,
  // requester: beats end with ack
  input  logic         valid,
  output logic         ready,
  input  logic         write, burst, bypass,        // a burst has four long words; its writes are always whole
  input  logic [26:2]  addr,
  input  logic [31:0]  wdata,
  input  logic [3:0]   be,                          // be[3]: bits 31:24, the lowest address
  output logic         ack,
  output logic [31:0]  rdata,
  // memory: whole lines, m_wdata[255:248] and m_be[31] are the lowest address
  output logic         m_valid,
  input  logic         m_ready,
  output logic         m_write,
  output logic [26:5]  m_addr,
  output logic [255:0] m_wdata,
  output logic [31:0]  m_be,
  input  logic         m_rvalid,
  input  logic [255:0] m_rdata
);
  typedef enum logic [3:0] {INIT, IDLE, LOOK, READ, WRITE, VICTIM0, VICTIM1, FETCH, FILL0, FILL1, BEATS, BYPASS_WRITE} state_t;
  typedef struct packed {logic [1:0] valid, dirty; logic [11:0] tag;} entry_t;
  state_t state;
  logic [9:0] clear;
  logic r_write, r_burst, r_bypass;
  logic [26:2] r_addr;
  logic [3:0] r_be;
  logic [1:0] word, left, way;                      // the beat in hand, beats after it, the line's way
  logic [1:0] keep;                                 // halves that a fetch must not touch
  entry_t entry;                                    // the entry of that way after this request
  logic do_fetch, fetch_pending, fetched, store_pending;
  logic [255:0] line, store_data;
  logic [31:0] store_be;
  logic [26:5] store_addr;
  wire [9:0] set = r_addr[14:5];
  wire half = r_addr[4];

  // ---- memories, one port each
  entry_t tag_ram[4][1024], tags[4];
  logic [1:0] next_ram[1024], victim;
  logic [9:0] tag_addr; logic tag_read; logic [3:0] tag_write; entry_t tag_data;
  logic next_write; logic [1:0] next_data;
  logic [12:0] bank_addr[4]; logic bank_read; logic [3:0] bank_be[4]; logic [31:0] bank_in[4], bank_out[4];
  for (genvar w = 0; w < 4; w++) begin : g_tag
    always_ff @(posedge clk)
      if (tag_write[w]) tag_ram[w][tag_addr] <= tag_data; else if (tag_read) tags[w] <= tag_ram[w][tag_addr];
  end
  always_ff @(posedge clk) if (next_write) next_ram[tag_addr] <= next_data; else if (tag_read) victim <= next_ram[tag_addr];
  for (genvar b = 0; b < 4; b++) begin : g_bank
    for (genvar k = 0; k < 4; k++) begin : g_byte
      logic [7:0] ram[8192];
      always_ff @(posedge clk)
        if (bank_be[b][k]) ram[bank_addr[b]] <= bank_in[b][8*k +: 8];
        else if (bank_read) bank_out[b][8*k +: 8] <= ram[bank_addr[b]];
    end
  end

  // ---- lookup
  logic [3:0] match; logic found; logic [1:0] found_way;
  always_comb begin
    for (int w = 0; w < 4; w++) match[w] = tags[w].valid != 0 && tags[w].tag == r_addr[26:15];
    found = match != 0;
    found_way = {match[3] | match[2], match[3] | match[1]};
  end
  wire hit = found && tags[found_way].valid[half];
  wire whole = r_write && r_burst;                  // stored without a fetch
  wire [1:0] use_way = found ? found_way : victim;
  wire evict = !found && tags[victim].dirty != 0;
  wire needs_memory = r_bypass || !(hit || whole && !evict);
  wire go = !(needs_memory && store_pending);       // the store buffer empties first: memory sees the right order
  wire [1:0] my_half = half ? 2'b10 : 2'b01;
  entry_t look_entry;
  always_comb begin
    look_entry.tag = r_addr[26:15];
    look_entry.valid = (found ? tags[found_way].valid : 2'b00) | (whole ? my_half : hit ? 2'b00 : 2'b11);
    look_entry.dirty = (found ? tags[found_way].dirty : 2'b00) | (r_write ? my_half : 2'b00);
  end

  function automatic logic [127:0] unrotate(logic [1:0] v);      // the half line of way v from the banks
    for (int i = 0; i < 4; i++) unrotate[127 - 32*i -: 32] = bank_out[2'(i) + v];
  endfunction
  function automatic logic [31:0] pick(logic [255:0] l, logic [2:0] w); return l[255 - 32*w -: 32]; endfunction
  wire [255:0] arrived = m_rvalid ? m_rdata : line;

  // ---- memory addresses and writes
  always_comb begin
    tag_addr = state == IDLE ? addr[14:5] : state == INIT ? clear : set;
    tag_read = state == IDLE && valid;
    tag_write = 0; tag_data = entry; next_write = 0; next_data = victim + 1'b1;
    bank_read = 0;
    for (int b = 0; b < 4; b++) begin
      bank_addr[b] = {addr[14:4], 2'(b) - addr[3:2]};
      bank_be[b] = 0; bank_in[b] = wdata;
    end
    case (state)
      INIT: begin tag_write = '1; tag_data = '0; next_write = 1; next_data = 0; end
      IDLE: bank_read = valid;
      LOOK: if (go && !r_bypass) begin
        bank_read = 1;
        for (int b = 0; b < 4; b++)
          bank_addr[b] = hit || !evict ? {set, half, 2'(b) - (word + 2'd1)} : {set, 1'b0, victim};
        if (!hit || r_write) begin tag_write[use_way] = 1; tag_data = look_entry; end
        next_write = !found;
      end
      READ: begin
        bank_read = 1;
        for (int b = 0; b < 4; b++) bank_addr[b] = {set, half, 2'(b) - (word + 2'd1)};
      end
      WRITE: for (int b = 0; b < 4; b++) begin
        bank_addr[b] = {set, half, way};
        if (2'(b) == word + way) bank_be[b] = r_burst ? 4'hF : r_be;
      end
      VICTIM0: begin bank_read = 1; for (int b = 0; b < 4; b++) bank_addr[b] = {set, 1'b1, way}; end
      FILL0, FILL1: for (int b = 0; b < 4; b++) begin
        automatic logic h = state == FILL1;
        automatic logic [1:0] w = 2'(b) - way;
        bank_addr[b] = {set, h, way};
        bank_in[b] = pick(line, {h, w});
        if (!keep[h]) bank_be[b] = '1;
      end
      default: ;
    endcase
  end

  assign ready = state == IDLE;
  assign m_valid = fetch_pending || store_pending;
  assign m_write = !fetch_pending;
  assign m_addr = fetch_pending ? r_addr[26:5] : store_addr;
  assign m_wdata = store_data;
  assign m_be = store_be;

  always_ff @(posedge clk) begin
    ack <= 0;
    if (m_valid && m_ready) begin if (fetch_pending) fetch_pending <= 0; else store_pending <= 0; end
    if (m_rvalid) begin line <= m_rdata; fetched <= 1; end
    case (state)
      INIT: begin clear <= clear + 1'b1; if (&clear) state <= IDLE; end
      IDLE: if (valid) begin
        r_write <= write; r_burst <= burst; r_bypass <= bypass; r_addr <= addr; r_be <= be;
        word <= addr[3:2]; left <= burst ? 2'd3 : 2'd0; fetched <= 0;
        state <= LOOK;
      end
      LOOK: if (go) begin
        way <= use_way; entry <= look_entry; keep <= found ? tags[found_way].valid : 2'b00;
        if (r_bypass) begin
          if (r_write) begin store_be <= 0; store_addr <= r_addr[26:5]; ack <= 1; state <= BYPASS_WRITE; end
          else begin fetch_pending <= 1; state <= FETCH; end
        end else if (hit) begin
          ack <= 1;
          if (r_write) state <= WRITE;
          else begin
            rdata <= bank_out[word + found_way]; word <= word + 1'b1; left <= left - 1'b1;
            state <= left == 0 ? IDLE : READ;
          end
        end else begin
          if (!whole) fetch_pending <= 1;
          if (evict) begin
            store_addr <= {tags[victim].tag, set};
            store_be <= {{16{tags[victim].dirty[0]}}, {16{tags[victim].dirty[1]}}};
            state <= VICTIM0;
          end else if (whole) begin ack <= 1; state <= WRITE; end
          else state <= FETCH;
        end
      end
      READ: begin
        rdata <= bank_out[word + way]; ack <= 1; word <= word + 1'b1; left <= left - 1'b1;
        if (left == 0) state <= IDLE;
      end
      WRITE: begin                                  // the bank takes wdata in the clock of ack
        word <= word + 1'b1; left <= left - 1'b1;
        if (left == 0) state <= IDLE; else ack <= 1;
      end
      VICTIM0: begin store_data[255:128] <= unrotate(way); state <= VICTIM1; end
      VICTIM1: begin
        store_data[127:0] <= unrotate(way); store_pending <= 1;
        if (whole) begin ack <= 1; state <= WRITE; end else state <= FETCH;
      end
      FETCH: if (m_rvalid || fetched) begin
        rdata <= pick(arrived, {half, word});
        if (!r_write) begin ack <= 1; word <= word + 1'b1; left <= left - 1'b1; end
        state <= r_bypass ? (left == 0 ? IDLE : BEATS) : FILL0;
      end
      FILL0, FILL1, BEATS: begin
        if (!r_write && left != 2'd3 && !(state != BEATS && !r_burst)) begin
          rdata <= pick(line, {half, word}); ack <= 1; word <= word + 1'b1; left <= left - 1'b1;
        end
        if (state == FILL0) state <= FILL1;
        else if (r_write) begin ack <= 1; state <= WRITE; end
        else if (state == FILL1) state <= r_burst ? BEATS : IDLE;
        else if (left == 0) state <= IDLE;
      end
      BYPASS_WRITE: begin
        for (int i = 0; i < 8; i++) if (3'(i) == {half, word}) begin
          store_data[255 - 32*i -: 32] <= wdata; store_be[31 - 4*i -: 4] <= r_burst ? 4'hF : r_be;
        end
        word <= word + 1'b1; left <= left - 1'b1;
        if (left == 0) begin store_pending <= 1; state <= IDLE; end else ack <= 1;
      end
      default: state <= INIT;
    endcase
    if (!rst_n) begin
      state <= INIT; clear <= 0; ack <= 0; fetch_pending <= 0; store_pending <= 0; fetched <= 0;
    end
  end
endmodule
