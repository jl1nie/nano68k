// T1, clocks and serial port. Contract: docs/system/console138k.md, Test circuits. Build: scripts/console138k.sh hello
// All of it runs on the 50 MHz input, so a PLL that does not work shows as a number and not as silence.
module hello #(
  parameter int SECOND = 50_000_000,          // clocks of clk in a measuring window (smaller in the bench)
  parameter int DIVISOR = 434,                // 115,200 baud
  parameter int BUILD = 0
) (
  input  logic clk,                           // 50 MHz
  input  logic uart_rx,
  input  logic key_aa13, key_f4, card_y13,     // levels as the pins give them, only reported
  output logic uart_tx,
  output logic led                            // V13: lights when high
);
  logic [15:0] por = '0;
  always_ff @(posedge clk) if (!por[15]) por <= por + 16'd1;
  wire reset = !por[15];

  wire clk25, pix_clk, ser_clk, lock25, lockv;
  tc_pll_cpu pll_cpu(.clkin(clk), .clk(clk25), .lock(lock25));
  tc_pll_video pll_video(.clkin(clk), .pix_clk, .ser_clk, .lock(lockv));

  // ---- the measuring windows start when both PLLs have locked, or after an eighth of a second without
  (* syn_preserve = 1 *) logic [1:0] l25_s, lv_s;
  logic run, tick;
  logic [31:0] count;
  always_ff @(posedge clk) begin
    l25_s <= {l25_s[0], lock25}; lv_s <= {lv_s[0], lockv};
    tick <= 1'b0;
    if (!run) begin
      count <= count + 32'd1;
      if ((l25_s[1] && lv_s[1]) || count == 32'(SECOND / 8)) begin run <= 1'b1; count <= '0; end
    end else if (count == 32'(SECOND - 1)) begin count <= '0; tick <= 1'b1; end
    else count <= count + 32'd1;
    if (reset) begin run <= 1'b0; tick <= 1'b0; count <= '0; end
  end

  wire [31:0] f25, f74, f371;
  tc_meter m25 (.clk, .run, .tick, .measured(clk25), .hz(f25));
  tc_meter m74 (.clk, .run, .tick, .measured(pix_clk), .hz(f74));
  tc_meter m371(.clk, .run, .tick, .measured(ser_clk), .hz(f371));

  // ---- a report once the first values exist, and for every '?'
  logic measured, wanted = 1'b1, report;
  wire rx_valid; wire [7:0] rx_byte;
  always_ff @(posedge clk) begin
    if (tick) measured <= 1'b1;
    report <= 1'b0;
    if (wanted && measured && !report) begin report <= 1'b1; wanted <= 1'b0; end
    if (rx_valid && rx_byte == "?") wanted <= 1'b1;
    if (reset) begin measured <= 1'b0; wanted <= 1'b1; report <= 1'b0; end
  end

  localparam TEXT = {"\015\012nano68k T1 hello, build ", 8'h80,
    "\015\012clk50 50000000 Hz reference\015\012clk25 ", 8'h81,
    " Hz\015\012clk74 ", 8'h82,
    " Hz\015\012clk371 ", 8'h83,
    " Hz\015\012lock25=", 8'h84, " lockvideo=", 8'h85,
    "\015\012key_aa13=", 8'h89, " key_f4=", 8'h8A, " card_y13=", 8'h8B,
    "\015\012framing=", 8'h86, " overrun=", 8'h87, " dropped=", 8'h88, "\015\012end\015\012"};
  wire framing, overrun; wire [31:0] dropped;
  (* syn_preserve = 1 *) logic [2:0] pin_a, pin_s;
  always_ff @(posedge clk) begin pin_a <= {card_y13, key_f4, key_aa13}; pin_s <= pin_a; end
  wire [11:0][31:0] val = {32'(pin_s[2]), 32'(pin_s[1]), 32'(pin_s[0]), dropped, 32'(overrun), 32'(framing), 32'(lv_s[1]), 32'(l25_s[1]), f371, f74, f25, 32'(BUILD)};
  tc_console #(.DIVISOR(DIVISOR), .LEN($bits(TEXT) / 8), .TEXT(TEXT), .NVAL(12), .ECHO(1'b1)) console(.clk, .reset,
    .rxd(uart_rx), .txd(uart_tx), .report, .val, .rx_valid, .rx_byte, .framing, .overrun, .dropped);

  // ---- one blink a second
  logic [31:0] blink;
  always_ff @(posedge clk) begin
    if (blink == 32'(SECOND / 2 - 1)) begin blink <= '0; led <= !led; end else blink <= blink + 32'd1;
    if (reset) begin blink <= '0; led <= 1'b0; end
  end
endmodule

// Frequency of `measured` against clk: it is divided by 32 in its own domain, and the edges of the result are counted
// in clk over a window of a second. Up to 800 MHz can be counted; the step is 32 Hz.
module tc_meter (
  input  logic clk, run, tick,                 // tick: last clock of a window
  input  logic measured,
  output logic [31:0] hz
);
  logic [4:0] divide = '0;
  always_ff @(posedge measured) divide <= divide + 5'd1;
  (* syn_preserve = 1 *) logic [2:0] s;
  logic [26:0] edges;
  wire rose = s[1] && !s[2];
  always_ff @(posedge clk) begin
    s <= {s[1:0], divide[4]};
    if (!run) begin edges <= '0; hz <= '0; end
    else if (tick) begin hz <= {edges, 5'd0}; edges <= 27'(rose); end
    else if (rose) edges <= edges + 27'd1;
  end
endmodule
