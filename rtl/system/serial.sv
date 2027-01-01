// Serial port of the 138K, 8N1, 256-byte FIFOs in block RAM. Contract: docs/system/m138k-devices.md
module serial #(parameter logic [31:0] CLOCK_HZ = 25_000_000) (
  input  logic        clk, rst_n, dev_reset,        // dev_reset: the CPU's RESET instruction
  input  logic        sel, we,                      // sel: an access to this device, held until ack or err
  input  logic [11:0] addr,
  input  logic [3:0]  be,
  input  logic [31:0] wdata,
  output logic        ack, err,
  output logic [31:0] rdata,
  output logic        irq, idle,                    // idle: everything is sent
  input  logic        rxd,
  output logic        txd,
  // byte port for host_link.sv; all inputs 0 without one. Contract: docs/host/README.md, The circuit
  input  logic lk_on, lk_put, lk_req, input logic [7:0] lk_put_data, lk_data,
  output logic lk_rx, lk_lost, lk_sent, lk_fifo, lk_busy, lk_reset, output logic [7:0] lk_rx_data, lk_fifo_data
);
  localparam logic [15:0] DIVISOR = 16'((CLOCK_HZ + 57600) / 115200);
  logic [15:0] div; logic [1:0] enable; logic overrun, framing;
  logic [7:0] rx_mem [0:255], tx_mem [0:255], rx_q, tx_q;
  logic [8:0] rx_in, rx_out, tx_in, tx_out;         // one bit more than the address
  wire [8:0] rx_used = rx_in - rx_out, tx_used = tx_in - tx_out;
  logic rx_ready, tx_ready;                         // rx_q, tx_q hold the oldest byte
  wire tx_room = !tx_used[8];

  wire first = sel && !ack && !err, bad = be != 4'hF;
  wire go = first && !bad && addr[11:4] == 0, wr = go && we;
  wire pop = go && !we && addr[3:2] == 0 && rx_ready, push = wr && addr[3:2] == 0 && tx_room;

  logic tx_busy; logic [8:0] tx_shift; logic [3:0] tx_bits; logic [15:0] tx_time;
  wire tx_link = !tx_busy && lk_req;                // the link's bytes go between those of the send FIFO
  wire take = !tx_busy && tx_ready && !lk_req;
  (* syn_preserve = 1 *) logic [2:0] rx_s;
  logic [1:0] rx_state; logic [2:0] rx_bits; logic [7:0] rx_shift; logic [15:0] rx_time;
  localparam logic [1:0] IDLE = 0, START = 1, DATA = 2, STOP = 3;
  wire rx = rx_s[2], sample = rx_time == 0;
  wire arrived = rx_state == STOP && sample, store = (arrived && !lk_on || lk_put) && !rx_used[8];
  assign idle = tx_used == 0 && !tx_busy && !lk_req;
  assign lk_rx = arrived, lk_rx_data = rx_shift, lk_lost = lk_put && rx_used[8];
  assign lk_sent = tx_link && rst_n, lk_fifo = take && rst_n, lk_fifo_data = tx_q;
  assign lk_busy = tx_busy, lk_reset = !rst_n;

  always_ff @(posedge clk) begin if (push) tx_mem[tx_in[7:0]] <= wdata[7:0]; tx_q <= tx_mem[tx_out[7:0]]; end
  always_ff @(posedge clk) begin if (store) rx_mem[rx_in[7:0]] <= lk_put ? lk_put_data : rx_shift; rx_q <= rx_mem[rx_out[7:0]]; end

  always_ff @(posedge clk) begin
    ack <= first && !bad;
    err <= first && bad;
    rdata <= 0;
    if (go) case (addr[3:2])
      0: if (rx_ready) rdata <= {24'd0, rx_q};
      1: rdata <= {27'd0, framing, overrun, idle, tx_room, rx_ready};
      2: rdata <= {30'd0, enable};
      3: rdata <= {16'd0, div};
    endcase
    irq <= (enable[0] && rx_used != 0) || (enable[1] && tx_used <= 128);
    if (wr && addr[3:2] == 1) begin if (wdata[3]) overrun <= 0; if (wdata[4]) framing <= 0; end
    if (wr && addr[3:2] == 2) enable <= wdata[1:0];
    if (wr && addr[3:2] == 3) div <= wdata[15:0] < 16 ? 16'd16 : wdata[15:0];
    // The memories answer a clock later, so a byte is ready one clock after the pointers say so.
    rx_ready <= rx_used != 0 && !pop;
    tx_ready <= tx_used != 0;                       // stale after take, but then the sender is busy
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
    end else if (tx_link || take) begin
      tx_busy <= 1; txd <= 0; tx_shift <= {1'b1, tx_link ? lk_data : tx_q};
      tx_bits <= 9; tx_time <= div - 1'b1;
      if (take) tx_out <= tx_out + 1'b1;
    end

    // Sample in the middle of each bit, timed from the falling edge of the start bit.
    rx_s <= {rx_s[1:0], rxd};
    rx_time <= rx_time - 1'b1;
    case (rx_state)
      IDLE: if (rx_s[2:1] == 2'b10) begin rx_state <= START; rx_time <= div >> 1; end
      START: if (sample) begin rx_state <= rx ? IDLE : DATA; rx_bits <= 0; rx_time <= div - 1'b1; end
      DATA: if (sample) begin
        rx_shift <= {rx, rx_shift[7:1]}; rx_bits <= rx_bits + 1'b1; rx_time <= div - 1'b1;
        if (rx_bits == 7) rx_state <= STOP;
      end
      STOP: if (sample) begin
        rx_state <= IDLE;                           // the next start needs a falling edge
        if (!rx) framing <= 1;
        if (!lk_on) begin if (rx_used[8]) overrun <= 1; else rx_in <= rx_in + 1'b1; end
      end
    endcase
    if (lk_put) begin if (rx_used[8]) overrun <= 1; else rx_in <= rx_in + 1'b1; end
    if (!rst_n || dev_reset) begin
      enable <= 0; overrun <= 0; framing <= 0; irq <= 0; ack <= 0; err <= 0;
      rx_in <= 0; rx_out <= 0; rx_ready <= 0; rx_state <= IDLE; rx_s <= 3'b111;
    end
    if (!rst_n) begin div <= DIVISOR; tx_in <= 0; tx_out <= 0; tx_ready <= 0; tx_busy <= 0; txd <= 1; end
  end
endmodule
