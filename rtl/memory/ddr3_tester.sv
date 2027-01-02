// Memory test through the CPU side of ddr3_bridge, reported as text. Contract: docs/memory/ddr3.md, Memory test.
// First a small write and read of its own, reported apart. Then in a loop: walking ones (data, address, byte enables), all 2^AW lines with pseudorandom data and its inverse, a random mix
// in two regions of 2^MIX_AW lines that must stay equal, and all lines again with a pause before they are read.
module ddr3_tester #(
  parameter int AW = 22,                          // log2 of the lines tested, 8 to 22
  parameter int MIX_AW = 15,                      // log2 of the lines of one mix region, below AW
  parameter int MIX_OPS = 1 << 20,
  parameter int PAUSE = 250_000_000,              // clocks
  parameter int FIRST = 1024,                     // lines of the first check, at most 2^AW
  parameter int CLOCK_MHZ = 25,
  parameter int DIV = 217,                        // clocks per bit of the serial port
  parameter int HANG = 1 << 24                    // clocks without progress that count as stuck
) (
  input  logic         clk,
  input  logic         por_n,                     // asynchronous, power-on only: restarts the calibration time
  input  logic         m_reset,                   // system reset: the test starts again
  input  logic         calibrated,
  input  logic         lost,                      // the bridge saw calibration go away
  output logic         m_valid, m_write,
  input  logic         m_ready, m_rvalid,
  output logic [26:5]  m_addr,
  output logic [255:0] m_wdata,
  output logic [31:0]  m_be,
  input  logic [255:0] m_rdata,
  output logic         uart_tx,
  output logic         led                        // off: not calibrated; blinking: no error so far; on: error, lost or stuck
);
  typedef enum logic [4:0] {FIRST_W, FIRST_R, DATA_W, DATA_R, ADDR_W, ADDR_R, BG_W, BE_W, BE_R, FILL_W, FILL_R, INV_W, INV_R,
                            INIT_W, MIX, CHECK, KEEP_W, KEEP_WAIT, KEEP_R} phase_t;
  typedef enum logic [3:0] {HELLO, WAITCAL, CAL, RUN, ERRS, SUM, LOST, STUCK, HALT} state_t;
  localparam logic [255:0] BG = {8{32'h5A5AC3C3}};
  function automatic logic [31:0] xs(input logic [31:0] x);
    logic [31:0] y;
    y = x ^ (x << 13); y = y ^ (y >> 17); return y ^ (y << 5);
  endfunction

  state_t state; phase_t ph;
  logic [31:0] n, loops, errors, seed, timer, wr_clocks, rd_clocks, cal_clocks, hang, pause_count;
  logic [15:0] now, lat_min, lat_max;
  logic was_calibrated; logic [23:0] blink;

  // ---- calibration time and the reset of everything else
  always_ff @(posedge clk or negedge por_n)
    if (!por_n) begin cal_clocks <= 0; was_calibrated <= 0; end
    else begin
      was_calibrated <= calibrated;
      if (was_calibrated && !calibrated) cal_clocks <= 0;
      else if (!calibrated) cal_clocks <= cal_clocks + 1;
    end
  wire restart = m_reset || (was_calibrated && !calibrated);

  // ---- what phase ph does with request n
  logic [31:0] total;
  always_comb case (ph)
    FIRST_W, FIRST_R: total = FIRST;
    DATA_W, DATA_R: total = 256;
    ADDR_W, ADDR_R: total = AW + 1;
    BG_W, BE_W, BE_R: total = 32;
    INIT_W: total = 32'd2 << MIX_AW;
    MIX: total = 32'(MIX_OPS) << 1;
    CHECK: total = 32'd2 << MIX_AW;
    KEEP_WAIT: total = 0;
    default: total = 32'd1 << AW;
  endcase
  wire writing = ph == MIX ? seed[31] : ph inside {FIRST_W, DATA_W, ADDR_W, BG_W, BE_W, FILL_W, INV_W, INIT_W, KEEP_W};
  wire pairs = ph == MIX || ph == CHECK;          // two requests for the same line of the two regions

  logic [21:0] line;
  always_comb case (ph)
    DATA_W, DATA_R: line = {14'd0, n[7:0]};
    ADDR_W, ADDR_R: line = n == 0 ? 22'd0 : 22'd1 << (n[4:0] - 5'd1);
    BG_W, BE_W, BE_R: line = {17'd0, n[4:0]};
    MIX: line = 22'(seed[MIX_AW-1:0]) | (22'(n[0]) << MIX_AW);
    CHECK: line = 22'(n[MIX_AW:1]) | (22'(n[0]) << MIX_AW);
    default: line = n[21:0];
  endcase

  // expected contents of a line, which is also what a write phase stores there
  function automatic logic [255:0] pattern(input phase_t p, input logic [21:0] l, input logic [3:0] loop);
    logic [2:0] kind; logic [21:0] a;
    kind = p inside {FIRST_W, FIRST_R} ? 3'd4 : p inside {ADDR_W, ADDR_R} ? 3'd1 : p inside {INIT_W, MIX} ? 3'd2 : p inside {KEEP_W, KEEP_R} ? 3'd3 : 3'd0;
    a = p == INIT_W ? l & ((22'd1 << MIX_AW) - 22'd1) : l;
    for (int i = 0; i < 8; i++) pattern[32*i +: 32] = xs({4'hA ^ loop, kind, a, 3'(i)}) ^ {32{p inside {INV_W, INV_R}}};
    if (p inside {DATA_W, DATA_R}) pattern = 256'd1 << l[7:0];
    if (p == BG_W) pattern = BG;
    if (p == BE_W) pattern = ~BG;
    if (p == BE_R) for (int i = 0; i < 32; i++) pattern[8*i +: 8] = i == int'(l[4:0]) ? ~BG[8*i +: 8] : BG[8*i +: 8];
  endfunction

  logic [255:0] random_data; logic [31:0] random_be;
  always_comb begin
    for (int i = 0; i < 8; i++) random_data[32*i +: 32] = xs(seed ^ {29'h0ACE1, 3'(i)});
    random_be = xs(seed ^ 32'hDEADBEEF);
  end

  // ---- requests and answers
  logic [3:0] outstanding;
  logic [21:0] asked [8]; logic [15:0] stamp [8]; logic [2:0] asked_in, asked_out;
  wire free = !m_valid || m_ready;
  wire load = state == RUN && free && n < total && (writing || outstanding != 4'd8);
  wire accepted = m_valid && m_ready;
  wire answer = m_rvalid && outstanding != 0;

  // answer -> stage 1: expected and got -> stage 2: compared by words -> stage 3: counted
  logic second, v1, v2;
  logic [255:0] first, got1, want1, got2, want2; logic [21:0] a1, a2; logic [7:0] ne2;
  wire bad = v2 && ne2 != 0;
  wire idle = !m_valid && outstanding == 0 && !v1 && !v2;
  wire done = state == RUN && n == total && idle && (ph != KEEP_WAIT || pause_count == 32'(PAUSE));

  logic [21:0] log_addr [16] /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [255:0] log_want [16] /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [255:0] log_got [16] /* synthesis syn_ramstyle = "distributed_ram" */;
  logic [3:0] logged, shown;

  always_ff @(posedge clk) begin
    if (load) begin
      m_write <= writing; m_addr <= line;
      m_wdata <= ph == MIX ? random_data : pattern(ph, line, loops[3:0]);
      m_be <= ph == MIX ? random_be : ph == BE_W ? 32'd1 << n[4:0] : '1;
    end
    if (accepted && !m_write) begin asked[asked_in] <= m_addr; stamp[asked_in] <= now; end
    if (answer && pairs && !second) first <= m_rdata;
    got1 <= m_rdata; a1 <= asked[asked_out];
    want1 <= pairs ? first : pattern(ph, asked[asked_out], loops[3:0]);
    got2 <= got1; want2 <= want1; a2 <= a1;
    for (int i = 0; i < 8; i++) ne2[i] <= got1[32*i +: 32] != want1[32*i +: 32];
    if (bad && logged != 4'd10) begin log_addr[logged] <= a2; log_want[logged] <= want2; log_got[logged] <= got2; end
  end

  // ---- report: a list of items for each report
  typedef enum logic [2:0] {I_END, I_TEXT, I_DEC, I_QUOT, I_HEX} item_t;
  item_t kind; logic [127:0] text; logic [39:0] num; logic [31:0] den; logic [255:0] hex; logic [6:0] digits;
  logic [4:0] step;
  wire [39:0] bytes_mhz = (40'd32 << AW) * 40'(CLOCK_MHZ);
  always_comb begin
    kind = I_END; text = "\r\n"; num = 0; den = 1; hex = 0; digits = 0;
    case (state)
      HELLO: if (step == 0) begin kind = I_TEXT; text = "\r\nddr3 test\r\n"; end
      CAL: case (step)
        0: begin kind = I_TEXT; text = "cal us "; end
        1: begin kind = I_QUOT; num = 40'(cal_clocks); den = 32'(CLOCK_MHZ); end
        2: kind = I_TEXT;
        default: ;
      endcase
      ERRS: case (step)
        0: begin kind = I_TEXT; text = "E "; end
        1: begin kind = I_HEX; hex[255:228] = {1'b0, log_addr[shown], 5'd0}; digits = 7; end
        2: begin kind = I_TEXT; text = " want "; end
        3: begin kind = I_HEX; hex = log_want[shown]; digits = 64; end
        4: begin kind = I_TEXT; text = " got "; end
        5: begin kind = I_HEX; hex = log_got[shown]; digits = 64; end
        6: kind = I_TEXT;
        default: ;
      endcase
      SUM: case (ph)
        FIRST_R, BE_R, CHECK, KEEP_R: case (step)
          0: begin kind = I_TEXT; text = ph == FIRST_R ? "first" : ph == BE_R ? "walk" : ph == CHECK ? "mix" : "refresh"; end
          1: begin kind = I_TEXT; text = " errors "; end
          2: begin kind = I_DEC; num = 40'(errors); end
          3: kind = I_TEXT;
          4: if (ph == KEEP_R) begin kind = I_TEXT; text = "loop "; end
          5: if (ph == KEEP_R) begin kind = I_DEC; num = 40'(loops + 1); end
          6: if (ph == KEEP_R) begin kind = I_TEXT; text = " errors "; end
          7: if (ph == KEEP_R) begin kind = I_DEC; num = 40'(errors); end
          8: if (ph == KEEP_R) begin kind = I_TEXT; text = " latency "; end
          9: if (ph == KEEP_R) begin kind = I_DEC; num = 40'(lat_min); end
          10: if (ph == KEEP_R) begin kind = I_TEXT; text = " to "; end
          11: if (ph == KEEP_R) begin kind = I_DEC; num = 40'(lat_max); end
          12: if (ph == KEEP_R) begin kind = I_TEXT; text = " clocks\r\n"; end
          default: ;
        endcase
        INV_R: case (step)
          0: begin kind = I_TEXT; text = "fill write "; end
          1: begin kind = I_QUOT; num = bytes_mhz; den = wr_clocks; end
          2: begin kind = I_TEXT; text = " read "; end
          3: begin kind = I_QUOT; num = bytes_mhz; den = rd_clocks; end
          4: begin kind = I_TEXT; text = " MB/s errors "; end
          5: begin kind = I_DEC; num = 40'(errors); end
          6: kind = I_TEXT;
          default: ;
        endcase
        default: ;
      endcase
      LOST: if (step == 0) begin kind = I_TEXT; text = "calibration "; end
            else if (step == 1) begin kind = I_TEXT; text = "lost\r\n"; end
      STUCK: case (step)
        0: begin kind = I_TEXT; text = "stuck phase "; end
        1: begin kind = I_DEC; num = 40'(ph); end
        2: begin kind = I_TEXT; text = " at "; end
        3: begin kind = I_HEX; hex[255:228] = {1'b0, outstanding != 0 ? asked[asked_out] : m_addr, 5'd0}; digits = 7; end
        4: if (lost) begin kind = I_TEXT; text = ", lost"; end else kind = I_TEXT;
        5: if (lost) kind = I_TEXT;
        default: ;
      endcase
      default: ;
    endcase
  end

  // ---- printer: text, decimal, quotient and hexadecimal, one character at a time
  typedef enum logic [2:0] {P_IDLE, P_TEXT, P_HEX, P_DIV, P_DEC} print_t;
  print_t pr;
  logic [255:0] chars; logic [6:0] left; logic [39:0] value, quot; logic [40:0] rem; logic [31:0] divisor;
  logic [3:0] place, digit; logic started;
  logic [39:0] power;
  always_comb case (place)
    0: power = 40'd1;           1: power = 40'd10;          2: power = 40'd100;         3: power = 40'd1000;
    4: power = 40'd10000;       5: power = 40'd100000;      6: power = 40'd1000000;     7: power = 40'd10000000;
    8: power = 40'd100000000;   9: power = 40'd1000000000;  10: power = 40'd10000000000;
    default: power = 40'd100000000000;
  endcase
  logic [9:0] shifter; logic [3:0] bits; logic [15:0] bit_time;
  wire tx_idle = bits == 0;
  logic put; logic [7:0] char;
  always_comb begin
    put = 0; char = 0;
    if (tx_idle) case (pr)
      P_TEXT: begin char = chars[127:120]; put = left != 0 && char != 0; end
      P_HEX: begin
        char = chars[255:252] < 4'd10 ? "0" + 8'(chars[255:252]) : "a" + 8'(chars[255:252]) - 8'd10;
        put = left != 0;
      end
      P_DEC: if (value < power) begin char = "0" + 8'(digit); put = digit != 0 || started || place == 0; end
      default: ;
    endcase
  end
  wire reporting = state inside {HELLO, CAL, ERRS, SUM, LOST, STUCK};
  wire printed = reporting && pr == P_IDLE && tx_idle && kind == I_END;

  always_ff @(posedge clk) begin
    if (m_reset) begin bits <= 0; shifter <= '1; end
    else if (put) begin shifter <= {1'b1, char, 1'b0}; bits <= 10; bit_time <= 16'(DIV - 1); end
    else if (bits != 0) begin
      if (bit_time != 0) bit_time <= bit_time - 1;
      else begin bit_time <= 16'(DIV - 1); shifter <= {1'b1, shifter[9:1]}; bits <= bits - 1; end
    end
    case (pr)
      P_IDLE: if (reporting && kind != I_END) begin
        step <= step + 1;
        value <= num; place <= 11; digit <= 0; started <= 0;
        quot <= num; rem <= 0; divisor <= den;
        case (kind)
          I_TEXT: begin chars <= {128'd0, text}; left <= 16; pr <= P_TEXT; end
          I_HEX: begin chars <= hex; left <= digits; pr <= P_HEX; end
          I_QUOT: begin left <= 40; pr <= P_DIV; end
          default: pr <= P_DEC;
        endcase
      end
      P_TEXT: if (left == 0) pr <= P_IDLE;
              else if (tx_idle) begin chars <= chars << 8; left <= left - 1; end
      P_HEX: if (left == 0) pr <= P_IDLE;
             else if (tx_idle) begin chars <= chars << 4; left <= left - 1; end
      P_DIV: if (left == 0) begin value <= quot; pr <= P_DEC; end
             else begin
               if ({rem[39:0], quot[39]} >= 41'(divisor)) begin
                 rem <= {rem[39:0], quot[39]} - 41'(divisor); quot <= {quot[38:0], 1'b1};
               end else begin rem <= {rem[39:0], quot[39]}; quot <= {quot[38:0], 1'b0}; end
               left <= left - 1;
             end
      P_DEC: if (value >= power) begin value <= value - power; digit <= digit + 1; end
             else if (tx_idle) begin
               if (digit != 0) started <= 1;
               digit <= 0;
               if (place == 0) pr <= P_IDLE; else place <= place - 1;
             end
      default: pr <= P_IDLE;
    endcase
    if (restart || printed) step <= 0;
    if (restart) pr <= P_IDLE;
  end
  assign uart_tx = shifter[0];

  // ---- the test
  wire stuck = state == RUN && hang == 32'(HANG);
  logic told;                                    // `lost` has been reported
  always_ff @(posedge clk) begin
    now <= now + 1; blink <= blink + 1;
    if (load) begin
      m_valid <= 1; n <= n + 1;
      if (ph == MIX && n[0]) seed <= xs(seed);
    end else if (m_ready) m_valid <= 0;
    if (accepted && !m_write) asked_in <= asked_in + 1;
    if (answer) begin
      asked_out <= asked_out + 1;
      if (pairs) second <= !second;
      if (now - stamp[asked_out] < lat_min) lat_min <= now - stamp[asked_out];
      if (now - stamp[asked_out] > lat_max) lat_max <= now - stamp[asked_out];
    end
    outstanding <= outstanding + 4'(load && !writing) - 4'(answer);
    v1 <= answer && (!pairs || second); v2 <= v1;
    if (bad) begin errors <= errors + 1; if (logged != 4'd10) logged <= logged + 1; end
    hang <= state != RUN || accepted || answer || (!m_valid && outstanding == 0) ? 0 : hang + 1;
    if (!(n == total && idle)) timer <= timer + 1;   // stops with the phase, not with its report
    if (ph == KEEP_WAIT && state == RUN && pause_count != 32'(PAUSE)) pause_count <= pause_count + 1;

    case (state)
      HELLO: if (printed) state <= WAITCAL;
      WAITCAL: if (calibrated) state <= CAL;
      CAL: if (printed) begin state <= RUN; ph <= FIRST_W; n <= 0; second <= 0; timer <= 0; end
      RUN: if (done) begin
        if (ph == FILL_W) wr_clocks <= timer;
        if (ph == FILL_R) rd_clocks <= timer;
        if (shown != logged) state <= ERRS;
        else if (lost && !told) state <= LOST;
        else if (ph inside {FIRST_R, BE_R, INV_R, CHECK, KEEP_R}) state <= SUM;
        else begin ph <= phase_t'(ph + 5'd1); n <= 0; second <= 0; timer <= 0; pause_count <= 0; end
      end else if (stuck) state <= STUCK;
      ERRS: if (printed) begin shown <= shown + 1; state <= RUN; end    // done is still true
      SUM: if (printed) begin
        state <= RUN; n <= 0; second <= 0; timer <= 0; pause_count <= 0;
        if (ph == KEEP_R) begin ph <= DATA_W; loops <= loops + 1; seed <= xs(seed); end
        else ph <= phase_t'(ph + 5'd1);
      end
      LOST: if (printed) begin told <= 1; state <= RUN; end
      STUCK: if (printed) state <= HALT;
      default: ;
    endcase

    if (restart) begin
      state <= HELLO; ph <= DATA_W; n <= 0; m_valid <= 0; outstanding <= 0; asked_in <= 0; asked_out <= 0; second <= 0;
      v1 <= 0; v2 <= 0; told <= 0; errors <= 0; logged <= 0; shown <= 0; loops <= 0; seed <= 32'h2545F491; hang <= 0;
      lat_min <= '1; lat_max <= 0;
    end
  end

  wire failed = errors != 0 || lost || state == STUCK || state == HALT;
  assign led = calibrated && (failed || blink[23]);
endmodule
