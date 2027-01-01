// Serial port, 8N1, 16-byte FIFOs. Registers: docs/system/nano.md
module uart #(parameter logic [15:0] DIVISOR = 141) (
  input logic clk, reset, go, we, input logic [3:1] a, input logic [15:0] d,   // go: one clock per access
  output logic [15:0] q, output logic irq,
  input logic rxd, output logic txd,
  // byte port for host_link.sv; all inputs 0 without one. Contract: docs/host/README.md, The circuit
  input  logic lk_on, lk_put, lk_req, input logic [7:0] lk_put_data, lk_data,
  output logic lk_rx, lk_lost, lk_sent, lk_fifo, lk_busy, lk_reset, output logic [7:0] lk_rx_data, lk_fifo_data
);
  logic [15:0] div; logic [1:0] enable; logic overrun, framing;
  logic [7:0] rx_mem [0:15], tx_mem [0:15];
  logic [4:0] rx_in, rx_out, tx_in, tx_out;      // one bit more than the address
  wire [4:0] rx_used = rx_in - rx_out, tx_used = tx_in - tx_out;
  wire rx_any = rx_used != 0, tx_room = !tx_used[4];
  wire wr = go && we, pop = go && !we && a == 0 && rx_any, push = wr && a == 0 && tx_room;
  logic tx_busy; logic [8:0] tx_shift; logic [3:0] tx_bits; logic [15:0] tx_time;
  logic [2:0] rx_s; logic [1:0] rx_state; logic [2:0] rx_bits; logic [7:0] rx_shift; logic [15:0] rx_time;
  localparam logic [1:0] IDLE = 0, START = 1, DATA = 2, STOP = 3;
  wire rx = rx_s[2], sample = rx_time == 0;

  // The link's bytes go between those of the send FIFO.
  wire tx_link = !tx_busy && lk_req, tx_next = !tx_busy && !lk_req && tx_used != 0;
  assign lk_rx = rx_state == STOP && sample, lk_rx_data = rx_shift, lk_lost = lk_put && rx_used[4];
  assign lk_sent = tx_link && !reset, lk_fifo = tx_next && !reset, lk_fifo_data = tx_mem[tx_out[3:0]];
  assign lk_busy = tx_busy, lk_reset = reset;

  assign irq = (enable[0] && rx_any) || (enable[1] && tx_used <= 8);
  always_comb case (a)
    0: q = rx_any ? {8'b0, rx_mem[rx_out[3:0]]} : 16'b0;
    1: q = {11'b0, framing, overrun, tx_used == 0 && !tx_busy, tx_room, rx_any};
    2: q = {14'b0, enable};
    3: q = div;
    default: q = 0;
  endcase
  always_ff @(posedge clk) if (push) tx_mem[tx_in[3:0]] <= d[7:0];
  always_ff @(posedge clk)
    if ((lk_rx && !lk_on || lk_put) && !rx_used[4]) rx_mem[rx_in[3:0]] <= lk_put ? lk_put_data : rx_shift;

  always_ff @(posedge clk) begin
    if (wr && a == 2) enable <= d[1:0];
    if (wr && a == 3) div <= d;
    if (wr && a == 1) begin if (d[3]) overrun <= 0; if (d[4]) framing <= 0; end
    if (pop) rx_out <= rx_out + 1'b1;
    if (push) tx_in <= tx_in + 1'b1;

    if (tx_busy) begin
      tx_time <= tx_time - 1'b1;
      if (tx_time == 0) begin
        tx_time <= div - 1'b1;
        {tx_shift, txd} <= {1'b1, tx_shift};
        tx_bits <= tx_bits - 1'b1;
        if (tx_bits == 0) tx_busy <= 0;
      end
    end else if (tx_link || tx_next) begin
      tx_busy <= 1; txd <= 0; tx_shift <= {1'b1, tx_link ? lk_data : tx_mem[tx_out[3:0]]};
      tx_bits <= 9; tx_time <= div - 1'b1;
      if (tx_next) tx_out <= tx_out + 1'b1;
    end

    // Sample in the middle of each bit, timed from the falling edge of the start bit.
    rx_s <= {rx_s[1:0], rxd};
    rx_time <= rx_time - 1'b1;
    case (rx_state)
      IDLE: if (rx_s[2:1] == 2'b10) begin rx_state <= START; rx_time <= div >> 1; end
      START: if (sample) begin
        rx_state <= rx ? IDLE : DATA; rx_bits <= 0; rx_time <= div - 1'b1;
      end
      DATA: if (sample) begin
        rx_shift <= {rx, rx_shift[7:1]}; rx_bits <= rx_bits + 1'b1; rx_time <= div - 1'b1;
        if (rx_bits == 7) rx_state <= STOP;
      end
      STOP: if (sample) begin
        rx_state <= IDLE;                        // the next start needs a falling edge
        if (!rx) framing <= 1;
        if (!lk_on) begin if (rx_used[4]) overrun <= 1; else rx_in <= rx_in + 1'b1; end
      end
    endcase
    if (lk_put) begin if (rx_used[4]) overrun <= 1; else rx_in <= rx_in + 1'b1; end
    if (reset) begin
      div <= DIVISOR; enable <= 0; overrun <= 0; framing <= 0;
      rx_in <= 0; rx_out <= 0; tx_in <= 0; tx_out <= 0;
      tx_busy <= 0; txd <= 1; rx_state <= IDLE; rx_s <= 3'b111;
    end
  end
endmodule
