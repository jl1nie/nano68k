// Serial side of T1 and T2: rtl/system/uart.sv, a printer for one report with numbers in it, and the echo queue.
// TEXT holds LEN characters; a byte 80h + n prints val[n] in decimal. report is one clock; one given while a report
// is being printed is kept. A report goes out in one piece, echoed bytes wait in the queue meanwhile.
module tc_console #(
  parameter int DIVISOR = 434,                 // clocks a bit
  parameter int LEN = 1,
  parameter logic [8*LEN-1:0] TEXT = "?",
  parameter int NVAL = 1,
  parameter bit ECHO = 1'b0                    // give every byte but '?' back
) (
  input  logic clk, reset,
  input  logic rxd,
  output logic txd,
  input  logic report,
  input  logic [NVAL-1:0][31:0] val,
  output logic rx_valid,                       // one clock for each byte received
  output logic [7:0] rx_byte,
  output logic framing, overrun,               // of the UART, sticky
  output logic [31:0] dropped                  // echo bytes lost because the queue was full
);
  // ---- UART: one access at a time
  typedef enum logic [1:0] {STATUS, READ, WRITE} bus_t;
  bus_t bus;
  wire go = bus != STATUS, we = bus == WRITE;
  wire [3:1] a = bus == STATUS ? 3'd1 : 3'd0;
  wire [15:0] q;
  logic [7:0] tx_byte;
  uart #(.DIVISOR(16'(DIVISOR))) port(.clk, .reset, .go, .we, .a, .d({8'd0, tx_byte}), .q, .irq(), .rxd, .txd,
    .lk_on(1'b0), .lk_put(1'b0), .lk_req(1'b0), .lk_put_data(8'd0), .lk_data(8'd0), .lk_rx(), .lk_lost(), .lk_sent(),
    .lk_fifo(), .lk_busy(), .lk_reset(), .lk_rx_data(), .lk_fifo_data());

  // ---- report printer
  localparam int IW = $clog2(LEN) + 1;
  logic printing, pending, number, started, p_valid, p_take;
  logic [IW-1:0] idx;
  logic [3:0] pos, digit;
  logic [31:0] rem, pow;
  logic [NVAL-1:0][31:0] held;                 // the values of one moment
  localparam int AW = $clog2(8 * LEN);         // bits of an index into TEXT
  wire [7:0] c = TEXT[AW'({IW'(LEN - 1) - idx, 3'b000}) +: 8];
  wire last_char = idx == IW'(LEN - 1);
  always_comb case (pos)
    4'd0: pow = 32'd1000000000;  4'd1: pow = 32'd100000000;  4'd2: pow = 32'd10000000;  4'd3: pow = 32'd1000000;
    4'd4: pow = 32'd100000;      4'd5: pow = 32'd10000;      4'd6: pow = 32'd1000;      4'd7: pow = 32'd100;
    4'd8: pow = 32'd10;
    default: pow = 32'd1;
  endcase
  wire subtract = rem >= pow, shown = digit != 0 || started || pos == 4'd9;
  assign p_valid = printing && (number ? !subtract && shown : !c[7]);
  wire [7:0] p_byte = number ? {4'h3, digit} : c;

  always_ff @(posedge clk) begin
    if (report) pending <= 1'b1;
    if (!printing) begin
      if (pending) begin printing <= 1'b1; pending <= report; idx <= '0; number <= 1'b0; held <= val; end
    end else if (number) begin
      if (subtract) begin rem <= rem - pow; digit <= digit + 4'd1; end
      else if (!shown || p_take) begin             // next digit, or the character after the number
        digit <= 4'd0;
        if (shown) started <= 1'b1;
        if (pos == 4'd9) begin
          number <= 1'b0;
          if (last_char) printing <= 1'b0; else idx <= idx + 1'b1;
        end else pos <= pos + 4'd1;
      end
    end else if (c[7]) begin
      number <= 1'b1; started <= 1'b0; pos <= 4'd0; digit <= 4'd0; rem <= held[32'(c[6:0]) < NVAL ? c[6:0] : 7'd0];
    end else if (p_take) begin
      if (last_char) printing <= 1'b0; else idx <= idx + 1'b1;
    end
    if (reset) begin printing <= 1'b0; pending <= 1'b0; number <= 1'b0; end
  end

  // ---- echo queue, 4 KiB of block RAM
  logic [7:0] queue [0:4095], head;
  logic [12:0] wp, rp;
  logic head_valid;
  wire [12:0] used = wp - rp;
  wire arrived = bus == READ, wanted = ECHO && q[7:0] != "?";
  wire push = arrived && wanted && !used[12];
  wire from_queue = !printing && head_valid;
  logic printing_q;                               // where tx_byte came from
  wire pop = bus == WRITE && !printing_q;
  always_ff @(posedge clk) begin
    if (push) queue[wp[11:0]] <= q[7:0];
    head <= queue[rp[11:0]];
  end
  assign p_take = bus == STATUS && !q[0] && q[1] && p_valid;

  assign rx_valid = arrived, rx_byte = q[7:0];
  always_ff @(posedge clk) begin
    case (bus)
      STATUS: begin
        framing <= q[4]; overrun <= q[3];
        if (q[0]) bus <= READ;                    // receiving goes first: sending can wait
        else if (q[1] && (p_valid || from_queue)) begin
          bus <= WRITE; tx_byte <= printing ? p_byte : head; printing_q <= printing;
        end
      end
      default: bus <= STATUS;
    endcase
    head_valid <= used != 0 && !pop;
    if (push) wp <= wp + 13'd1;
    if (pop) rp <= rp + 13'd1;
    if (arrived && wanted && used[12]) dropped <= dropped + 32'd1;
    if (reset) begin bus <= STATUS; wp <= '0; rp <= '0; head_valid <= 1'b0; dropped <= '0; framing <= 1'b0; overrun <= 1'b0; end
  end
endmodule
