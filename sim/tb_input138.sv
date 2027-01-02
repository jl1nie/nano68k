// input138.sv against a model. Contract: docs/system/input138.md, acceptance 1. +seed=N +half=NS (half a CPU clock: 20 is
// 25 MHz, 14.815 is 33.75 MHz) +n=events. usb_clk is 48 MHz at a random phase; a report's values are there only with its
// strobe. Parts: directed cases; serial events (reports, CPU accesses, resets) each compared with the model; all four
// sources at once while the CPU pops, checked source by source.
`timescale 1ns/1ps
module tb_input138 #(parameter int CLOCK_HZ = 2_500_000, parameter bit BLOCK = 0);   // the 8 ms are CLOCK_HZ/125 clocks: 20,000 here
  localparam int HOLD = CLOCK_HZ / 125;
  localparam int ID = 0, STATUS = 4, INTEN = 8, HEAD = 12, DATA = 16, POP = 20;
  real half = 20, usb_half = 10.4167, T;
  logic clk = 0, usb_clk = 0;
  logic rst_n = 0, dev_reset = 0, sel = 0, we = 0; logic [11:0] addr = 0; logic [3:0] be = 0; logic [31:0] wdata = 0;
  wire ack, err, irq; wire [31:0] rdata, value; logic attached = 0;
  logic [1:0] kbd_report = 0, mouse_report = 0;
  logic [1:0][7:0] kbd_modifiers = 0, mouse_btn = 0, mouse_wheel = 0;
  logic [1:0][47:0] kbd_keys = 0;
  logic [1:0][11:0] mouse_dx = 0, mouse_dy = 0;
  input138 #(.CLOCK_HZ(CLOCK_HZ), .BLOCK(BLOCK)) dut(.*);
  int seed, events, cycle = 0;
  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("half=%f", half)) half = 20;
    T = 2 * half;
    void'($urandom(seed));
    #($urandom_range(40000) * 0.001);
    forever #half clk = !clk;
  end
  initial begin #($urandom_range(20000) * 0.001); forever #usb_half usb_clk = !usb_clk; end
  always @(posedge clk) cycle++;

  // ---- clock crossing: a holding register is read at least two CPU clocks after it was written
  realtime struck[4];
  always @(posedge usb_clk) for (int s = 0; s < 2; s++) begin
    if (kbd_report[s]) struck[s] = $realtime;
    if (mouse_report[s]) struck[2+s] = $realtime;
  end
  always @(posedge clk) if (rst_n && !dev_reset) for (int i = 0; i < 4; i++)
    if (dut.ev[i] && $realtime - struck[i] < 2*T - 0.002) $fatal(1, "report read %0.3f ns after it was written", $realtime - struck[i]);

  // ---- the USB side: one report
  realtime sent[4] = '{-1e9, -1e9, -1e9, -1e9};
  task automatic spacing(int i); while ($realtime - sent[i] < 100_000) @(negedge usb_clk); endtask
  task automatic send_kbd(int s, logic [55:0] v);
    spacing(s); @(negedge usb_clk);
    kbd_modifiers[s] = v[55:48]; kbd_keys[s] = v[47:0]; kbd_report[s] = 1; sent[s] = $realtime;
    @(negedge usb_clk); kbd_report[s] = 0; kbd_modifiers[s] = 8'($urandom); kbd_keys[s] = {16'($urandom), 32'($urandom)};
  endtask
  task automatic send_mouse(int s, int btn, int dx, int dy, int dw);
    spacing(2+s); @(negedge usb_clk);
    mouse_btn[s] = 8'(btn); mouse_dx[s] = 12'(dx); mouse_dy[s] = 12'(dy); mouse_wheel[s] = 8'(dw); mouse_report[s] = 1; sent[2+s] = $realtime;
    @(negedge usb_clk); mouse_report[s] = 0;
    mouse_btn[s] = 8'($urandom); mouse_dx[s] = 12'($urandom); mouse_dy[s] = 12'($urandom); mouse_wheel[s] = 8'($urandom);
  endtask

  // ---- the CPU
  logic [31:0] got; bit refused, irq_ack;
  task automatic access(bit write, int offset, logic [31:0] d = 0, logic [3:0] lanes = 4'hF);
    @(negedge clk); sel = 1; we = write; addr = 12'(offset); wdata = d; be = lanes;
    @(negedge clk); while (!ack && !err) @(negedge clk);
    got = rdata; refused = err; irq_ack = irq; sel = 0; we = 0;
  endtask
  task automatic read(int offset, logic [31:0] want);
    access(0, offset); if (refused || got !== want) $fatal(1, "register %0h is %h, want %h, cycle %0d", offset, got, want, cycle);
  endtask
  task automatic write(int offset, logic [31:0] d); access(1, offset, d); if (refused) $fatal(1, "write of %0h refused", offset); endtask

  // ---- the model: what is queued, and when
  logic [63:0] q[$];
  logic [55:0] k_cur[2], k_last[2];
  logic [7:0] b_cur[2], b_last[2];
  int sx[2], sy[2], sw[2];
  realtime queued[2];
  bit m_lost, m_inten;
  int n_records[4], n_lost = 0, n_full = 0, n_sat = 0, n_reset = 0, n_timed = 0;
  function automatic void clear_model;
    q.delete(); m_lost = 0; m_inten = 0;
    for (int s = 0; s < 2; s++) begin k_cur[s] = 0; k_last[s] = 0; b_cur[s] = 0; b_last[s] = 0; sx[s] = 0; sy[s] = 0; sw[s] = 0; queued[s] = -1e9; end
  endfunction
  function automatic bit moved(int s); return sx[s] != 0 || sy[s] != 0 || sw[s] != 0; endfunction
  // what the circuit queues now; only: that mouse's record, because its 8 ms have passed
  function automatic void settle(int only = -1);
    for (int s = 0; s < 2; s++) if (k_cur[s] != k_last[s] && q.size() < 32) begin
      q.push_back({k_cur[s][47:32], k_cur[s][55:48], 3'd0, 1'(s), 4'd1, k_cur[s][31:0]}); k_last[s] = k_cur[s]; n_records[s]++;
    end
    for (int s = 0; s < 2; s++) if ((only < 0 || s == only) && (b_cur[s] != b_last[s] || (moved(s) && $realtime >= queued[s] + HOLD*T)) && q.size() < 32) begin
      q.push_back({8'(sw[s]), 8'd0, b_cur[s], 3'd0, 1'(s), 4'd2, 16'(sx[s]), 16'(sy[s])});
      queued[s] = only >= 0 && b_cur[s] == b_last[s] ? queued[s] + HOLD*T : $realtime;   // the circuit's time, though we may come later
      b_last[s] = b_cur[s]; sx[s] = 0; sy[s] = 0; sw[s] = 0; n_records[2+s]++;
    end
    if (q.size() == 32) n_full++;
  endfunction
  // movement that waits for its 8 ms: let each come due by itself, earliest first, and never have anything else happen near
  // that moment, also not while the queue is full
  task automatic timers;
    forever begin
      int s; realtime due; s = -1; due = 0;
      for (int i = 0; i < 2; i++) begin
        realtime d; d = queued[i] + HOLD*T;
        if (moved(i) && $realtime >= d - 60*T && ($realtime < d + 60*T || q.size() < 32) && (s < 0 || d < due)) begin s = i; due = d; end
      end
      if (s < 0) return;
      while ($realtime < due + 60*T) @(negedge clk);
      settle(s); n_timed++;
    end
  endtask
  task automatic check_state;
    read(STATUS, {18'd0, 6'(q.size()), 6'd0, m_lost, q.size() != 0});
    if (irq !== (m_inten && q.size() != 0)) $fatal(1, "interrupt %b, records %0d, enabled %b, cycle %0d", irq, q.size(), m_inten, cycle);
  endtask
  task automatic check_head;
    logic [63:0] want; want = q.size() != 0 ? q[0] : 64'd0;
    repeat (1 + $urandom_range(1)) begin read(HEAD, want[63:32]); read(DATA, want[31:0]); end
  endtask
  task automatic pop;
    write(POP, 1);
    if (q.size() != 0) void'(q.pop_front());
    if (irq_ack !== (m_inten && q.size() != 0)) $fatal(1, "interrupt at the acknowledge of POP, cycle %0d", cycle);
    repeat (5) @(negedge clk); settle(); repeat (100) @(negedge clk);
  endtask
  task automatic set_inten(bit v);
    write(INTEN, {$urandom_range(1) != 0 ? 31'h7FFFFFFF : 31'd0, v}); m_inten = v;
    if (irq_ack !== (v && q.size() != 0)) $fatal(1, "interrupt at the acknowledge of INTEN, cycle %0d", cycle);
    read(INTEN, {31'd0, v});
  endtask
  task automatic model_kbd(int s, logic [55:0] v);
    spacing(s); timers(); send_kbd(s, v); repeat (12) @(negedge clk); timers_due();
    if (k_cur[s] != k_last[s] && v != k_cur[s]) begin m_lost = 1; n_lost++; end
    k_cur[s] = v; settle(); repeat (100) @(negedge clk);
  endtask
  task automatic model_mouse(int s, int btn, int dx, int dy, int dw);
    spacing(2+s); timers(); send_mouse(s, btn, dx, dy, dw); repeat (12) @(negedge clk); timers_due();
    if (b_cur[s] != b_last[s] && 8'(btn) != b_cur[s]) begin m_lost = 1; n_lost++; end
    b_cur[s] = 8'(btn);
    sx[s] += dx; sy[s] += dy; sw[s] += dw;
    if (sx[s] > 32767 || sx[s] < -32768 || sy[s] > 32767 || sy[s] < -32768 || sw[s] > 127 || sw[s] < -128) n_sat++;
    sx[s] = sx[s] > 32767 ? 32767 : sx[s] < -32768 ? -32768 : sx[s];
    sy[s] = sy[s] > 32767 ? 32767 : sy[s] < -32768 ? -32768 : sy[s];
    sw[s] = sw[s] > 127 ? 127 : sw[s] < -128 ? -128 : sw[s];
    settle(); repeat (100) @(negedge clk);
  endtask
  // waiting for the 100 us of this source may have brought a timer due
  task automatic timers_due;
    for (int i = 0; i < 2; i++) if (moved(i) && q.size() < 32 && $realtime >= queued[i] + HOLD*T - 40*T)
      $fatal(1, "bench: a timer came due during a report");
  endtask
  task automatic reset_all(bit restart);
    @(negedge clk); if (restart) rst_n = 0; else dev_reset = 1;
    repeat (5 + $urandom_range(20)) @(negedge clk);
    if ($urandom_range(1) != 0) begin send_kbd($urandom_range(1), 56'h0123456789ABCD); repeat (10) @(negedge clk); end   // dropped
    if (irq !== 0) $fatal(1, "interrupt in reset");
    rst_n = 1; dev_reset = 0; clear_model(); n_reset++;
    repeat (5) @(negedge clk); check_state(); check_head(); read(INTEN, 0);
  endtask

  function automatic logic [55:0] some_keys(int s);
    case ($urandom_range(9))
      0: return 56'd0;
      1: return k_cur[s];
      2: return k_last[s];
      3: return k_cur[s] ^ (56'd1 << $urandom_range(55));
      default: return {8'($urandom), 16'($urandom), 32'($urandom)};
    endcase
  endfunction
  function automatic int some_move;
    case ($urandom_range(7))
      0, 1, 2: return 0;
      3: return 2047;
      4: return -2048;
      default: return $urandom_range(40) - 20;
    endcase
  endfunction

  // ---- directed cases
  task automatic directed;
    int c0, d;
    read(ID, 32'h4E384849); check_state(); check_head(); read(INTEN, 0); read(POP, 0);
    pop(); check_state();                            // with none waiting
    write(ID, 32'hFFFFFFFF); write(HEAD, 32'hFFFFFFFF); write(DATA, 32'hFFFFFFFF); read(ID, 32'h4E384849);
    for (int o = 24; o < 4096; o += 4) begin write(o, 32'hFFFFFFFF); read(o, 0); end
    check_state(); read(INTEN, 0);
    set_inten(1);
    model_kbd(1, 56'h02_04_05_06_07_08_09); check_state(); read(HEAD, 32'h04050211); read(DATA, 32'h06070809);
    for (int l = 0; l < 15; l++) for (int o = 0; o < 24; o += 4) begin
      access(1, o, '1, 4'(l)); if (!refused) $fatal(1, "size %b at %0h not refused", l, o);
      access(0, o, 0, 4'(l)); if (!refused) $fatal(1, "size %b at %0h not refused", l, o);
    end
    check_state(); check_head();
    write(POP, 32'hFFFFFFFE); check_state();           // bit 0 is not set
    set_inten(0); set_inten(1); pop(); check_state();
    model_kbd(1, 56'h02_04_05_06_07_08_09); check_state();   // the same report again: no record
    // the 8 ms: the first movement is queued at once, the next when they have passed
    model_mouse(0, 0, 3, -4, 1); check_state(); read(HEAD, 32'h01000002); read(DATA, 32'h0003FFFC); pop();
    c0 = cycle; d = int'((queued[0] + HOLD*T - $realtime) / T);
    send_mouse(0, 0, -7, 9, -1);
    while (cycle - c0 < d - 40) @(negedge clk);
    check_state();                                    // not yet
    while (cycle - c0 < d + 20) @(negedge clk);
    sx[0] = -7; sy[0] = 9; sw[0] = -1; settle(); check_state(); read(HEAD, 32'hFF000002); read(DATA, 32'hFFF90009); pop();
    // a change of buttons does not wait
    model_mouse(0, 5, 0, 0, 0); check_state(); read(HEAD, 32'h00000502); pop();
    // a full queue: the newest state waits, the states between are lost, the sums stop at their ends
    for (int i = 0; i < 32; i++) model_kbd(0, 56'(i + 1));
    check_state(); read(STATUS, 32'h2001);
    model_kbd(0, 56'h111); read(STATUS, 32'h2001);        // waits
    model_kbd(0, 56'h222); read(STATUS, 32'h2003);        // the state between is gone
    write(STATUS, 2); m_lost = 0; read(STATUS, 32'h2001);
    for (int i = 0; i < 20; i++) model_mouse(1, 0, 2047, -2048, 127);
    model_mouse(1, 1, 0, 0, 0); read(STATUS, 32'h2001);
    model_mouse(1, 2, 0, 0, 0); read(STATUS, 32'h2003);
    write(STATUS, 1); read(STATUS, 32'h2003); write(STATUS, 2); m_lost = 0;
    while (q.size() > 2) begin check_head(); pop(); check_state(); end
    check_head(); pop();
    read(HEAD, 32'h7F000212); read(DATA, 32'h7FFF8000); pop(); check_state();
    reset_all(0); model_kbd(0, 56'h222); check_state(); read(HEAD, 32'h00000001); pop();   // held keys show again after RESET
    reset_all(1);
    // a report that arrives in the clocks around the end of the 8 ms, where the record takes the sum: nothing is lost
    for (int k = -12; k <= 4; k++) begin
      int x, c1; x = 0;
      reset_all(0);
      send_mouse(0, 0, 100, 0, 0); c1 = cycle;          // queued at once
      send_mouse(0, 0, 1, 0, 0);                        // waits
      while (cycle - c1 < HOLD + k) @(negedge clk);
      send_mouse(0, 0, 10, 0, 0);
      repeat (2*HOLD + 100) @(negedge clk);
      forever begin access(0, DATA); x += int'($signed(got[31:16])); access(0, STATUS); if (!got[0]) break; write(POP, 1); end
      if (x != 111) $fatal(1, "movement %0d, want 111, with a report at the end of the 8 ms %0d", x, k);
    end
    reset_all(0);
  endtask

  // ---- serial random events
  task automatic random_events;
    int lazy; lazy = 0;
    set_inten(1);
    for (int i = 0; i < events; i++) begin
      int s; s = $urandom_range(1);
      if (i % 300 == 0) lazy = $urandom_range(2);
      case ($urandom_range(9))
        0, 1, 2: model_kbd(s, some_keys(s));
        3, 4, 5: model_mouse(s, $urandom_range(3) == 0 ? $urandom_range(7) : int'(b_cur[s]), some_move(), some_move(),
                             $urandom_range(3) == 0 ? (($urandom_range(3) == 0) ? 127 : $urandom_range(6) - 3) : 0);
        6, 7: if (lazy != 2 || $urandom_range(20) == 0) begin timers(); check_head(); pop(); if (lazy == 0) while (q.size() != 0) begin timers(); check_head(); pop(); end end
        8: if ($urandom_range(3) == 0) begin timers(); write(STATUS, {30'd0, 2'($urandom)}); if (wdata[1]) m_lost = 0; end
           else if ($urandom_range(3) == 0) begin timers(); set_inten(1'($urandom)); end
        default: if ($urandom_range(60) == 0) reset_all(1'($urandom)); else begin int n; n = $urandom_range(3000); repeat (n) begin @(negedge clk); timers(); end end
      endcase
      timers(); check_state();
      if ($urandom_range(5) == 0) check_head();
    end
  endtask

  // ---- all four sources at once. Each source's records must be its states in order; with no state lost, all of them
  logic [55:0] st_keys[2][$];
  logic [7:0] st_btn[2][$];
  int want_x[2], want_y[2];
  logic [63:0] taken[$];
  task automatic source_kbd(int s, int n);
    logic [55:0] v, last; last = 0;
    for (int i = 0; i < n; i++) begin
      repeat ($urandom_range(3000)) @(negedge usb_clk);
      do v = {8'($urandom), 16'($urandom), 32'($urandom)}; while (v == last);
      if (i == n - 1) v = 56'h5A + 56'(s);
      st_keys[s].push_back(v); last = v; send_kbd(s, v);
    end
  endtask
  task automatic source_mouse(int s, int n);
    logic [7:0] btn; btn = 0;
    for (int i = 0; i < n; i++) begin
      int dx, dy; dx = $urandom_range(20) - 10; dy = $urandom_range(20) - 10;
      repeat ($urandom_range(3000)) @(negedge usb_clk);
      if ($urandom_range(2) == 0 || i == n - 1) begin btn = i == n - 1 ? 8'h81 : btn ^ 8'(1 << $urandom_range(2)); st_btn[s].push_back(btn); end
      want_x[s] += dx; want_y[s] += dy;
      send_mouse(s, int'(btn), dx, dy, 0);
    end
  endtask
  task automatic storm(int n, int slow);
    bit done; int at_k[2], at_b[2], have_x[2], have_y[2]; logic [7:0] btn[2];
    done = 0; taken.delete();
    reset_all(0); set_inten(1);
    for (int s = 0; s < 2; s++) begin st_keys[s].delete(); st_btn[s].delete(); want_x[s] = 0; want_y[s] = 0; end
    fork
      begin
        fork source_kbd(0, n); source_kbd(1, n); source_mouse(0, n); source_mouse(1, n); join
        done = 1;
      end
      begin
        int empty; empty = 0;
        while (empty < 3) begin
          if (slow != 0) repeat ($urandom_range(slow)) @(negedge clk); else while (!irq && !done) @(negedge clk);
          access(0, HEAD); if (got[1:0] != 0) begin
            logic [31:0] h; h = got; access(0, DATA); taken.push_back({h, got}); write(POP, 1); empty = 0;
          end else if (done) begin empty++; repeat (HOLD + 100) @(negedge clk); end
        end
      end
    join
    access(0, STATUS);
    if (got[0] || got[13:8] != 0) $fatal(1, "records left");
    if (slow == 0 && got[1]) $fatal(1, "a state lost although the queue was emptied");
    if (slow != 0 && !got[1]) $fatal(1, "bench: the slow CPU lost nothing");
    for (int s = 0; s < 2; s++) begin at_k[s] = 0; at_b[s] = 0; have_x[s] = 0; have_y[s] = 0; btn[s] = 0; end
    foreach (taken[i]) begin
      logic [31:0] h, d; int s; {h, d} = taken[i]; s = int'(h[4]);
      if (h[1:0] == 1) begin
        logic [55:0] v; v = {h[15:8], h[31:16], d};
        while (slow != 0 && at_k[s] < st_keys[s].size() && st_keys[s][at_k[s]] != v) at_k[s]++;
        if (at_k[s] >= st_keys[s].size() || st_keys[s][at_k[s]] != v) $fatal(1, "keyboard %0d: record %h is not the next state", s, v);
        at_k[s]++;
      end else begin
        have_x[s] += int'($signed(d[31:16])); have_y[s] += int'($signed(d[15:0]));
        if (h[15:8] != btn[s]) begin
          btn[s] = h[15:8];
          while (slow != 0 && at_b[s] < st_btn[s].size() && st_btn[s][at_b[s]] != btn[s]) at_b[s]++;
          if (at_b[s] >= st_btn[s].size() || st_btn[s][at_b[s]] != btn[s]) $fatal(1, "mouse %0d: buttons %h are not the next", s, btn[s]);
          at_b[s]++;
        end
      end
    end
    for (int s = 0; s < 2; s++) begin
      if (at_k[s] != st_keys[s].size()) $fatal(1, "keyboard %0d: final state missing, %0d of %0d", s, at_k[s], st_keys[s].size());
      if (at_b[s] != st_btn[s].size()) $fatal(1, "mouse %0d: %0d of %0d button states", s, at_b[s], st_btn[s].size());
      if (have_x[s] != want_x[s] || have_y[s] != want_y[s]) $fatal(1, "mouse %0d moved %0d,%0d, want %0d,%0d", s, have_x[s], have_y[s], want_x[s], want_y[s]);
    end
  endtask

  initial begin
    if (!$value$plusargs("n=%d", events)) events = 6000;
    clear_model();
    #1000; @(negedge clk); rst_n = 1; repeat (10) @(negedge clk);
    directed();
    random_events();
    storm(400, 0);
    storm(400, int'(200_000 / T));
    if (events >= 5000 && (n_full == 0 || n_lost == 0 || n_sat == 0 || n_timed == 0 || n_reset < 3)) $fatal(1, "bench: a case was not reached: full %0d lost %0d saturated %0d timed %0d resets %0d", n_full, n_lost, n_sat, n_timed, n_reset);
    $display("PASS input138 seed=%0d clk %0.2f MHz: %0d events, records %0d %0d %0d %0d, %0d by the 8 ms, queue full %0d times, %0d states lost, %0d saturations, %0d resets",
      seed, 1000.0 / T, events, n_records[0], n_records[1], n_records[2], n_records[3], n_timed, n_full, n_lost, n_sat, n_reset);
    $finish;
  end
  initial begin #20s; $fatal(1, "timeout"); end
endmodule
