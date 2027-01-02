// SD card in SPI mode: single bytes, and 512-byte blocks with CRC16. Registers: docs/system/nano.md
module sd_spi (
  input logic clk, reset, go, buf_go, we, input logic [8:1] a, input logic [15:0] d,   // go: one clock per access
  output logic [15:0] q, buf_q, output logic irq,
  output logic sck, mosi, cs_n, input logic miso
);
  typedef enum logic [3:0] {IDLE, BYTE, R_TOKEN, R_DATA, R_CRC, W_TOKEN, W_DATA, W_CRC, W_REPLY, W_BUSY} state_t;
  state_t state;
  logic [7:0] n, tx, rx, in, high, tick; logic [6:0] sh; logic [2:0] bits;
  logic select, enable, done, crc_bad, token_bad;
  logic [8:0] count; logic [7:0] ptr; logic [15:0] crc;
  wire busy = state != IDLE;
  wire rise = busy && tick == 0 && !sck, fall = busy && tick == 0 && sck;
  wire last = fall && bits == 7;                 // in holds the whole byte
  wire abort = go && we && a[3:1] == 1 && d == 0;

  // Block buffer. The CPU has it while idle.
  logic [15:0] mem [0:255];
  wire store = last && state == R_DATA && count[0];
  wire [7:0] addr = busy ? ptr : a;
  always_ff @(posedge clk) begin
    if (busy ? store : buf_go && we) mem[addr] <= busy ? {high, in} : d;
    buf_q <= mem[addr];
  end

  assign irq = done && enable, cs_n = !select;
  always_comb case (a[3:1])
    0: q = {n, 6'b0, enable, select};
    2: q = {12'b0, token_bad, crc_bad, done, busy};
    3: q = {8'b0, rx};
    default: q = 0;
  endcase

  // The byte after the one that ends now.
  logic [7:0] next;
  always_comb case (state)
    W_TOKEN: next = buf_q[15:8];
    W_DATA: next = &count ? crc[15:8] : count[0] ? buf_q[15:8] : buf_q[7:0];
    W_CRC: next = count[0] ? 8'hff : crc[7:0];
    default: next = 8'hff;
  endcase

  always_ff @(posedge clk) begin
    if (go && we && a[3:1] == 0) {n, enable, select} <= {d[15:8], d[1:0]};
    if (go && we && a[3:1] == 2 && d[1]) done <= 0;
    if (go && we && a[3:1] == 3) tx <= d[7:0];
    tick <= tick == 0 ? n : tick - 1'b1;
    if (rise) begin
      sck <= 1; in <= {in[6:0], miso};
      if (state == R_DATA || state == R_CRC || state == W_DATA)
        crc <= {crc[14:0], 1'b0} ^ (crc[15] ^ (state == W_DATA ? mosi : miso) ? 16'h1021 : 16'h0);
    end
    if (fall) begin sck <= 0; bits <= bits + 1'b1; {mosi, sh} <= {sh, 1'b1}; end
    if (last) begin
      rx <= in; {mosi, sh} <= next; count <= count + 1'b1;
      case (state)
        BYTE: begin state <= IDLE; done <= 1; end
        R_TOKEN: begin
          count <= 0; crc <= 0;
          if (in == 8'hfe) state <= R_DATA;
          else if (in != 8'hff) begin state <= IDLE; done <= 1; token_bad <= 1; end
        end
        R_DATA: begin high <= in; if (count[0]) ptr <= ptr + 1'b1; if (&count) state <= R_CRC; end
        R_CRC: if (count[0]) begin state <= IDLE; done <= 1; crc_bad <= crc != 0; end
        W_TOKEN: begin count <= 0; crc <= 0; state <= W_DATA; end
        W_DATA: begin if (!count[0]) ptr <= ptr + 1'b1; if (&count) state <= W_CRC; end
        W_CRC: if (count[0]) state <= W_REPLY;
        W_REPLY: if (in != 8'hff) begin
          if (in[4:0] == 5'b00101) state <= W_BUSY;
          else begin state <= IDLE; done <= 1; token_bad <= 1; end
        end
        W_BUSY: if (in == 8'hff) begin state <= IDLE; done <= 1; end
        default: ;
      endcase
    end
    if (!busy) mosi <= 1;
    if (go && we && a[3:1] == 1 && !busy && d[15:2] == 0 && d[1:0] != 0) begin
      state <= d[1:0] == 1 ? BYTE : d[1:0] == 2 ? R_TOKEN : W_TOKEN;
      {mosi, sh} <= d[1:0] == 2 ? 8'hff : tx;
      done <= 0; crc_bad <= 0; token_bad <= 0; bits <= 0; ptr <= 0; tick <= n;
    end
    if (abort || reset) begin state <= IDLE; sck <= 0; mosi <= 1; end
    if (abort) begin done <= 0; crc_bad <= 0; token_bad <= 0; end
    if (reset) begin
      n <= 0; enable <= 0; select <= 0; done <= 0; crc_bad <= 0; token_bad <= 0; tx <= 0; rx <= 0; tick <= 0;
    end
  end
endmodule
