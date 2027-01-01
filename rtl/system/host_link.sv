// The PC line: console bytes and frames on the one serial port, beside uart.sv or serial.sv through their byte port.
// Contract: docs/host/README.md, "The line" and "The circuit".
//
// There is no reset: a reset of the CPU or the system must not change the mode of the line. lk_reset only tells that the
// port's sender is held, so that an answer it cut off is not continued.
module host_link #(
  parameter int CLOCK_HZ = 25_000_000,              // of clk; the 50 ms, 1 s and 3 s are counted from it
  parameter logic [7:0] MACHINE = 8'd2              // in HELLO's answer: 2 Nano, 8 138K
) (
  input  logic        clk,
  // the port's byte port
  output logic        lk_on,                        // received bytes come here instead of the receive FIFO
  input  logic        lk_rx,                        // a byte has arrived: lk_rx_data
  input  logic [7:0]  lk_rx_data,
  output logic        lk_put,                       // lk_put_data enters the receive FIFO
  output logic [7:0]  lk_put_data,
  input  logic        lk_lost,                      // it found the FIFO full
  output logic        lk_req,                       // send lk_data next; the send FIFO waits as long
  output logic [7:0]  lk_data,
  input  logic        lk_sent,                      // the sender took lk_data
  input  logic        lk_fifo,                      // the sender took lk_fifo_data from the send FIFO
  input  logic [7:0]  lk_fifo_data,
  input  logic        lk_busy, lk_reset,
  // status and the reports of one socket, in clk; see input138.sv. Values hold during the strobe
  output logic        attached,
  output logic        kbd_report = 0,
  output logic [7:0]  kbd_modifiers,
  output logic [47:0] kbd_keys,
  output logic        mouse_report = 0,
  output logic [7:0]  mouse_btn,
  output logic [11:0] mouse_dx = 0, mouse_dy = 0,   // signed
  output logic [7:0]  mouse_wheel = 0               // signed
);
  localparam logic [7:0] DLE = 8'h10;
  localparam int MS = CLOCK_HZ / 1000, MW = $clog2(MS);
  localparam logic [2:0] IDLE = 0, ESC = 1, LEN = 2, BODY = 3, CRCH = 4, CRCL = 5;

  // CRC-16 CCITT, high bit first. Over a frame and its own CRC it comes out zero.
  function automatic logic [15:0] crc16(logic [15:0] c, logic [7:0] d);
    logic [15:0] r;
    r = c;
    for (int i = 7; i >= 0; i--) r = {r[14:0], 1'b0} ^ (r[15] ^ d[i] ? 16'h1021 : 16'h0);
    return r;
  endfunction
  // HELLO as the PC sends it: always these seven bytes. Only the first is a DLE, so after a mismatch nothing but the
  // mismatching byte itself can start another one.
  function automatic logic [7:0] hello(logic [2:0] i);
    case (i)
      3'd0: return DLE;
      3'd1: return 8'h20;
      3'd2: return 8'h02;
      3'd3: return 8'h01;
      3'd4: return 8'h00;
      3'd5: return 8'hEE;
      default: return 8'hDF;
    endcase
  endfunction
  // movement between two frames, cut off at 2047 either way
  function automatic logic [11:0] clip(logic [15:0] d);
    if (!d[15] && d[14:11] != 0) return 12'h7FF;
    if (d[15] && (d[14:11] != 4'hF || d[10:0] == 0)) return 12'h801;
    return d[11:0];
  endfunction

  // ---- time, in milliseconds: since the last byte, the last good frame, the last good INPUT
  logic [MW-1:0] ms = 0;
  logic [5:0] quiet = 0;
  logic [11:0] age = 0;
  logic [9:0] input_age = 0;
  wire tick = ms == MW'(MS - 1);
  wire paused = quiet == 6'd51, silent = age == 12'd3001, unfed = input_age == 10'd1001;

  // ---- from the PC
  logic framed = 0;
  logic pend = 0; logic [7:0] b = 0;                // the byte that arrived and is not dealt with
  logic [2:0] held = 0;                             // plain: bytes of HELLO held back
  logic [2:0] out_i = 0, out_n = 0;                 // held bytes on their way into the FIFO
  logic [2:0] state = IDLE;
  logic is_hello = 0, is_input = 0, is_bye = 0;     // the frame's code
  logic len_1 = 0, len_2 = 0, len_13 = 0;
  logic [6:0] left = 0;
  logic [15:0] rx_crc = 0, bad = 0, lost = 0;
  logic [103:0] sr = 0;                             // the latest data bytes, INPUT's first on top
  wire releasing = out_i != out_n;
  wire step = pend && !releasing;
  wire [15:0] crc_next = crc16(rx_crc, b);
  wire frame_end = step && framed && state == CRCL, whole = frame_end && crc_next == 0;
  wire got_hello = whole && is_hello && len_2 && sr[15:0] == 16'h0100;
  wire got_input = whole && is_input && len_13;
  wire got_bye = whole && is_bye && len_1 && sr[7:0] == 0;
  wire first_hello = step && !framed && b == hello(held) && held == 3'd6;
  // a pause ends what was begun; a byte that is here is dealt with first
  wire give_up = paused && !pend && !releasing;
  wire console = step && (framed ? (state == IDLE && b != DLE) || (state == ESC && b == DLE) : held == 0 && b != hello(3'd0));
  assign lk_on = 1'b1;
  assign lk_put = releasing || console;
  assign lk_put_data = releasing ? hello(out_i) : b;
  assign attached = framed;

  // ---- INPUT: states and counters
  logic have = 0;                                   // xl, yl, wl are the counters of a frame
  logic armed = 0;                                  // an INPUT has come and not yet been released
  logic [15:0] xl = 0, yl = 0; logic [7:0] wl = 0;
  wire release_all = armed && unfed && state == IDLE && !pend;
  assign kbd_modifiers = sr[103:96];
  assign kbd_keys = sr[95:48];
  assign mouse_btn = sr[47:40];

  // ---- to the PC: the answers, and the second DLE of a console byte 10
  logic tx = 0, tx_bye = 0, dbl = 0, framed_tx = 0, closing = 0, hello_due = 0, bye_due = 0;
  logic [3:0] ti = 0;
  logic [15:0] tx_crc = 0, sent_bad = 0, sent_lost = 0;
  logic [7:0] answer;
  always_comb case (ti)
    4'd0: answer = DLE;
    4'd1: answer = tx_bye ? 8'h22 : 8'h20;
    4'd2: answer = tx_bye ? 8'h01 : 8'h06;
    4'd3: answer = tx_bye ? 8'h00 : 8'h01;
    4'd4: answer = tx_bye ? tx_crc[15:8] : MACHINE;
    4'd5: answer = tx_bye ? tx_crc[7:0] : sent_bad[15:8];
    4'd6: answer = sent_bad[7:0];
    4'd7: answer = sent_lost[15:8];
    4'd8: answer = sent_lost[7:0];
    4'd9: answer = tx_crc[15:8];
    default: answer = tx_crc[7:0];
  endcase
  assign lk_req = dbl || tx;
  assign lk_data = dbl ? DLE : answer;
  wire last_byte = ti == (tx_bye ? 4'd5 : 4'd10);
  wire start = !tx && !dbl && !lk_reset && (hello_due || bye_due);
  // the answer is over, sent or cut off by a reset of the port
  wire over = tx && (lk_reset || (lk_sent && !dbl && last_byte));

  always_ff @(posedge clk) begin
    kbd_report <= 0; mouse_report <= 0;
    ms <= tick ? '0 : ms + 1'b1;
    if (lk_rx) quiet <= 0; else if (tick && !paused) quiet <= quiet + 1'b1;
    if (got_hello || got_input || got_bye || first_hello) age <= 0; else if (tick && !silent) age <= age + 1'b1;
    if (got_input) input_age <= 0; else if (tick && !unfed) input_age <= input_age + 1'b1;
    if (lk_lost) lost <= lost + 1'b1;
    if (releasing) out_i <= out_i + 1'b1;

    if (step) begin
      pend <= 0;
      if (!framed) begin
        if (b == hello(held)) begin
          held <= held + 1'b1;
          if (held == 3'd6) begin held <= 0; framed <= 1; state <= IDLE; have <= 0; hello_due <= 1; closing <= 0; end
        end else if (held != 0) begin
          out_i <= 0; out_n <= held; held <= 0; pend <= 1;      // the held ones first, then this byte again
        end
      end else case (state)
        IDLE: if (b == DLE) state <= ESC;
        ESC: begin
          is_hello <= b == 8'h20; is_input <= b == 8'h21; is_bye <= b == 8'h22;
          rx_crc <= crc16(16'hFFFF, b);
          if (b >= 8'h20 && !b[7]) state <= LEN;
          else begin state <= IDLE; if (b != DLE) bad <= bad + 1'b1; end
        end
        LEN: begin
          len_1 <= b == 8'd1; len_2 <= b == 8'd2; len_13 <= b == 8'd13; left <= b[6:0]; rx_crc <= crc_next;
          if (b == 0 || b > 8'd64) begin state <= IDLE; bad <= bad + 1'b1; end else state <= BODY;
        end
        BODY: begin
          sr <= {sr[95:0], b}; rx_crc <= crc_next; left <= left - 1'b1;
          if (left == 7'd1) state <= CRCH;
        end
        CRCH: begin rx_crc <= crc_next; state <= CRCL; end
        default: begin
          state <= IDLE;
          if (!(got_hello || got_input || got_bye)) bad <= bad + 1'b1;
        end
      endcase
    end else if (give_up) begin
      if (held != 0) begin out_i <= 0; out_n <= held; held <= 0; end
      if (state != IDLE) begin state <= IDLE; bad <= bad + 1'b1; end
    end
    if (lk_rx) begin pend <= 1; b <= lk_rx_data; end

    if (got_hello) begin hello_due <= 1; bye_due <= 0; closing <= 0; end
    if (got_bye) bye_due <= 1;
    if (got_input) begin
      kbd_report <= 1; mouse_report <= 1; armed <= 1; have <= 1;
      mouse_dx <= have ? clip(sr[39:24] - xl) : 12'd0;
      mouse_dy <= have ? clip(sr[23:8] - yl) : 12'd0;
      mouse_wheel <= have ? sr[7:0] - wl : 8'd0;
      xl <= sr[39:24]; yl <= sr[23:8]; wl <= sr[7:0];
    end
    if (release_all) begin
      sr <= 0; mouse_dx <= 0; mouse_dy <= 0; mouse_wheel <= 0; kbd_report <= 1; mouse_report <= 1; armed <= 0;
    end

    if (lk_fifo && lk_fifo_data == DLE && framed_tx) dbl <= 1;
    if (lk_sent && dbl) dbl <= 0;
    if (lk_sent && tx && !dbl) begin
      ti <= ti + 1'b1;
      if (ti != 0 && ti <= (tx_bye ? 4'd3 : 4'd8)) tx_crc <= crc16(tx_crc, answer);
    end
    if (start) begin
      tx <= 1; ti <= 0; tx_bye <= !hello_due; tx_crc <= 16'hFFFF; sent_bad <= bad; sent_lost <= lost;
      // Console bytes are doubled from the HELLO answer on.
      if (hello_due) begin hello_due <= 0; framed_tx <= framed; end else bye_due <= 0;
    end
    if (over) begin
      tx <= 0;
      // After BYE's answer the line is plain: for the sender now, for the receiver when the last byte is out.
      if (tx_bye && !hello_due && !got_hello) begin framed_tx <= 0; closing <= 1; end
    end
    if (lk_reset) dbl <= 0;
    if (closing && !lk_busy && !got_hello) begin closing <= 0; framed <= 0; state <= IDLE; end

    if (framed && silent && !step) begin
      framed <= 0; framed_tx <= 0; state <= IDLE; hello_due <= 0; bye_due <= 0; closing <= 0;
    end
  end
endmodule
