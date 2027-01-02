// Keyboard and mouse: the reports of one or two sockets from the USB clock domain into one queue of records, and the
// registers. Contract: docs/system/input138.md; the Nano's one socket: docs/host/README.md
//
// Clock crossing. For each socket and kind of report the USB domain holds the report's values in a register and inverts a
// toggle, both at the clock of the strobe. Only the toggle is synchronised (two flip-flops and a third to see its edge).
// The CPU domain reads the holding register when it sees the edge, at the third of its clocks after the toggle or later.
// That is safe because:
//  - the register changed at the same USB edge as the toggle, so at least two CPU clocks (59 ns at 33.75 MHz) before it
//    is read; the paths from it need a constraint of at most that, not the CPU clock's own analysis;
//  - it does not change again while it is read, as reports of one kind and socket are at least 100 us apart and reading
//    takes under 4 CPU clocks. Reports closer together break this: one of two may be lost or torn.
// The toggles and holding registers have no reset, so that no reset can make a false edge. While the CPU side is in reset
// it follows the toggles, so that reports from before are dropped.
module input138 #(
  parameter logic [31:0] CLOCK_HZ = 25_000_000,
  parameter int SOCKETS = 2,                        // 1 or 2
  parameter logic [31:0] ID = 32'h4E38_4849,
  parameter bit BLOCK = 0,                          // queue in block RAM; a record is then seen a clock later
  parameter bit LOCAL0 = 0                          // socket 0's reports are synchronous to clk, not usb_clk
) (
  input  logic        clk, rst_n, dev_reset,        // dev_reset: the CPU's RESET instruction
  input  logic        sel, we,
  input  logic [11:0] addr,
  input  logic [3:0]  be,
  input  logic [31:0] wdata,
  output logic        ack, err,
  output logic [31:0] rdata,
  output logic        irq,
  output logic [31:0] value,                        // the register at addr, for a bus that keeps its own data register
  input  logic        attached,                     // STATUS bit 2: a PC is on the serial line
  // the two sockets, synchronous to usb_clk; values are taken in the clock of the strobe; key 1 in bits 47:40
  input  logic             usb_clk,
  input  logic [SOCKETS-1:0]       kbd_report,
  input  logic [SOCKETS-1:0][7:0]  kbd_modifiers,
  input  logic [SOCKETS-1:0][47:0] kbd_keys,
  input  logic [SOCKETS-1:0]       mouse_report,
  input  logic [SOCKETS-1:0][7:0]  mouse_btn,
  input  logic [SOCKETS-1:0][11:0] mouse_dx, mouse_dy, // signed
  input  logic [SOCKETS-1:0][7:0]  mouse_wheel         // signed
);
  localparam logic [31:0] HOLD = CLOCK_HZ / 125;    // 8 ms
  localparam int HW = $clog2(HOLD + 1);

  // ---- USB domain
  logic [SOCKETS-1:0][55:0] kbd_hold;
  logic [SOCKETS-1:0][39:0] mouse_hold;
  logic [SOCKETS-1:0] kbd_toggle, mouse_toggle;
  for (genvar s = 0; s < SOCKETS; s++) begin : g_hold
    logic [55:0] k; logic [39:0] m; logic kt = 0, mt = 0;
    assign kbd_hold[s] = k, mouse_hold[s] = m, kbd_toggle[s] = kt, mouse_toggle[s] = mt;
    if (s == 0 && LOCAL0) begin : g_clk
      always_ff @(posedge clk) begin
        if (kbd_report[s]) begin k <= {kbd_modifiers[s], kbd_keys[s]}; kt <= !kt; end
        if (mouse_report[s]) begin m <= {mouse_btn[s], mouse_dx[s], mouse_dy[s], mouse_wheel[s]}; mt <= !mt; end
      end
    end else begin : g_usb
      always_ff @(posedge usb_clk) begin
        if (kbd_report[s]) begin k <= {kbd_modifiers[s], kbd_keys[s]}; kt <= !kt; end
        if (mouse_report[s]) begin m <= {mouse_btn[s], mouse_dx[s], mouse_dy[s], mouse_wheel[s]}; mt <= !mt; end
      end
    end
  end

  // ---- CPU domain: an event is a report that has arrived; bits 1:0 keyboards, 3:2 mice
  (* syn_preserve = 1 *) logic [3:0] sync0, sync1;
  logic [3:0] seen;
  always_ff @(posedge clk) begin sync0 <= {2'(mouse_toggle), 2'(kbd_toggle)}; sync1 <= sync0; seen <= sync1; end
  wire [3:0] ev = sync1 ^ seen;

  // newest state of each device, and what its last record said
  logic [SOCKETS-1:0][55:0] kbd_cur, kbd_last;
  logic [SOCKETS-1:0][7:0] btn_cur, btn_last;
  logic signed [15:0] sum_x[SOCKETS], sum_y[SOCKETS];
  logic signed [7:0] sum_w[SOCKETS];
  logic [SOCKETS-1:0][HW-1:0] wait_left;                    // until movement alone may make the next record

  function automatic logic signed [15:0] add16(logic signed [15:0] a, logic [11:0] b);
    logic [16:0] s;
    s = {a[15], a} + {{5{b[11]}}, b};
    return s[16] == s[15] ? s[15:0] : s[16] ? 16'h8000 : 16'h7FFF;
  endfunction
  function automatic logic signed [7:0] add8(logic signed [7:0] a, logic [7:0] b);
    logic [8:0] s;
    s = {a[7], a} + {b[7], b};
    return s[8] == s[7] ? s[7:0] : s[8] ? 8'h80 : 8'h7F;
  endfunction

  // ---- the queue: one record a clock, keyboards first
  logic [4:0] in, out;
  logic [5:0] count;
  logic lost, inten;
  logic [3:0] want, grant;
  always_comb begin
    want = 0;
    for (int s = 0; s < SOCKETS; s++) begin
      want[s] = kbd_cur[s] != kbd_last[s];
      want[2+s] = btn_cur[s] != btn_last[s] || ((sum_x[s] != 0 || sum_y[s] != 0 || sum_w[s] != 0) && wait_left[s] == 0);
    end
    grant = count[5] ? 4'd0 : want & (~want + 4'd1);
  end
  wire push = grant != 0;
  logic [63:0] record;
  always_comb begin
    record = 0;
    for (int s = 0; s < SOCKETS; s++) begin
      if (grant[s]) record = {kbd_cur[s][47:32], kbd_cur[s][55:48], 3'd0, 1'(s), 4'd1, kbd_cur[s][31:0]};
      if (grant[2+s]) record = {sum_w[s], 8'd0, btn_cur[s], 3'd0, 1'(s), 4'd2, sum_x[s], sum_y[s]};
    end
  end

  // a state that waited for room, or was waiting its turn, and is replaced before it was queued
  logic state_lost;
  always_comb begin
    state_lost = 0;
    for (int s = 0; s < SOCKETS; s++) begin
      if (ev[s] && !grant[s] && kbd_cur[s] != kbd_last[s] && kbd_hold[s] != kbd_cur[s]) state_lost = 1;
      if (ev[2+s] && !grant[2+s] && btn_cur[s] != btn_last[s] && mouse_hold[s][39:32] != btn_cur[s]) state_lost = 1;
    end
  end

  // ---- registers. Unused offsets read 0 and ignore writes, as in the other devices
  wire first = sel && !ack && !err, bad = be != 4'hF;
  wire go = first && !bad && addr[11:5] == 0, wr = go && we;
  wire pop = wr && addr[4:2] == 3'd5 && wdata[0] && count != 0;
  wire [5:0] count_next = count + 6'(push) - 6'(pop);
  wire inten_next = wr && addr[4:2] == 3'd2 ? wdata[0] : inten;
  // The queue holds HEAD and DATA. A block RAM answers a clock later: a record pushed into an empty queue is shown once
  // it has been read. After a POP the next one is read in the POP's own answer clock, before any access can see it.
  logic [63:0] oldest; logic seen_head;
  if (BLOCK) begin : g_block
    logic [63:0] queue[32] /* synthesis syn_ramstyle = "block_ram" */;
    always_ff @(posedge clk) begin if (push) queue[in] <= record; oldest <= queue[out]; seen_head <= count != 0; end
  end else begin : g_lut
    logic [63:0] queue[32];
    always_ff @(posedge clk) if (push) queue[in] <= record;
    assign oldest = queue[out], seen_head = 1'b1;
  end
  wire [5:0] shown = seen_head ? count : 6'd0;
  wire [63:0] head = shown != 0 ? oldest : 64'd0;
  always_comb case (addr[4:2])
    3'd0: value = ID;
    3'd1: value = {18'd0, shown, 5'd0, attached, lost, shown != 0};
    3'd2: value = {31'd0, inten};
    3'd3: value = head[63:32];
    3'd4: value = head[31:0];
    default: value = 0;
  endcase

  always_ff @(posedge clk) begin
    ack <= first && !bad;
    err <= first && bad;
    rdata <= 0;
    if (go) rdata <= value;

    for (int s = 0; s < SOCKETS; s++) begin
      if (ev[s]) kbd_cur[s] <= kbd_hold[s];
      if (grant[s]) kbd_last[s] <= kbd_cur[s];
      if (ev[2+s]) btn_cur[s] <= mouse_hold[s][39:32];
      if (grant[2+s]) btn_last[s] <= btn_cur[s];
      // a record takes what had been added up before this clock
      sum_x[s] <= add16(grant[2+s] ? 16'sd0 : sum_x[s], ev[2+s] ? mouse_hold[s][31:20] : 12'd0);
      sum_y[s] <= add16(grant[2+s] ? 16'sd0 : sum_y[s], ev[2+s] ? mouse_hold[s][19:8] : 12'd0);
      sum_w[s] <= add8(grant[2+s] ? 8'sd0 : sum_w[s], ev[2+s] ? mouse_hold[s][7:0] : 8'd0);
      if (grant[2+s]) wait_left[s] <= HW'(HOLD - 1);
      else if (wait_left[s] != 0) wait_left[s] <= wait_left[s] - 1'b1;
    end
    if (push) in <= in + 5'd1;
    if (pop) out <= out + 5'd1;
    count <= count_next;
    lost <= state_lost || (lost && !(wr && addr[4:2] == 3'd1 && wdata[1]));
    inten <= inten_next;
    // From the values being written: a masked or ended interrupt is gone with the acknowledge.
    irq <= inten_next && count_next != 0;

    if (!rst_n || dev_reset) begin
      ack <= 0; err <= 0; irq <= 0; in <= 0; out <= 0; count <= 0; lost <= 0; inten <= 0;
      kbd_cur <= 0; kbd_last <= 0; btn_cur <= 0; btn_last <= 0; wait_left <= 0;
      for (int s = 0; s < SOCKETS; s++) begin sum_x[s] <= 0; sum_y[s] <= 0; sum_w[s] <= 0; end
    end
  end
endmodule
