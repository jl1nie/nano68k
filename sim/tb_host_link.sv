// host_link.sv on uart.sv (KIND 0) or serial.sv (KIND 1) against a model of the line. Contract: docs/host/README.md,
// acceptance 1. The PC drives rxd and listens on txd at 115200 baud, a CPU polls the port, the model reads the bytes the
// PC really sends (damaged ones too). The link's milliseconds are SCALE times shorter than real ones.
// +seed=N +steps=N (random steps) +timers (only the timer cases, for a build with SCALE 1)
`timescale 1ns/1ps
module tb_host_link #(parameter int KIND = 0, parameter int HZ = 16_200_000, parameter int SCALE = 10);
  localparam real BIT = 1.0e9 / 115200, UNIT = 1.0e6 / SCALE;           // one link millisecond in ns
  localparam real T50 = 50 * UNIT, T1 = 1000 * UNIT, T3 = 3000 * UNIT;
  localparam int DEPTH = KIND == 0 ? 16 : 256;
  localparam logic [7:0] MACHINE = KIND == 0 ? 8'd2 : 8'd8;

  logic clk = 0; always #(5.0e8 / HZ) clk = !clk;
  logic rst = 1, drst = 0;                          // reset of the port; the 138K's RESET instruction
  logic rxd = 1; wire txd;
  wire lk_on, lk_rx, lk_put, lk_lost, lk_req, lk_sent, lk_fifo, lk_busy, lk_reset;
  wire [7:0] lk_rx_data, lk_put_data, lk_data, lk_fifo_data;
  wire attached, kbd_report, mouse_report; wire [7:0] kbd_modifiers, mouse_btn, mouse_wheel;
  wire [47:0] kbd_keys; wire [11:0] mouse_dx, mouse_dy;
  host_link #(.CLOCK_HZ(HZ / SCALE), .MACHINE(MACHINE)) link(.*);

  // ---- the port and the CPU's accesses
  logic go = 0, we = 0, sel = 0; logic [3:1] a = 0; logic [15:0] d = 0; logic [11:0] addr = 0; logic [31:0] wdata = 0;
  wire [15:0] uq; wire [31:0] rdata; wire ack, err, irq, idle;
  if (KIND == 0) begin : g_uart
    uart #(.DIVISOR(16'((HZ + 57600) / 115200))) port(.clk, .reset(rst || drst), .go, .we, .a, .d, .q(uq), .irq, .rxd, .txd,
      .lk_on, .lk_put, .lk_req, .lk_put_data, .lk_data, .lk_rx, .lk_lost, .lk_sent, .lk_fifo, .lk_busy, .lk_reset,
      .lk_rx_data, .lk_fifo_data);
    assign rdata = 0, ack = 0, err = 0, idle = 0;
  end else begin : g_serial
    serial #(.CLOCK_HZ(HZ)) port(.clk, .rst_n(!rst), .dev_reset(drst), .sel, .we, .addr, .be(4'hF), .wdata, .ack, .err, .rdata,
      .irq, .idle, .rxd, .txd, .lk_on, .lk_put, .lk_req, .lk_put_data, .lk_data, .lk_rx, .lk_lost, .lk_sent,
      .lk_fifo, .lk_busy, .lk_reset, .lk_rx_data, .lk_fifo_data);
    assign uq = 0;
  end
  logic [31:0] got;
  task automatic access(bit write, int r, logic [31:0] v = 0);
    @(negedge clk);
    if (KIND == 0) begin
      we = write; a = 3'(r); d = v[15:0]; go = 1; #1 got = {16'd0, uq}; @(negedge clk); go = 0;
    end else begin
      we = write; addr = 12'(4 * r); wdata = v; sel = 1;
      @(negedge clk); while (!ack && !rst && !drst) @(negedge clk);
      got = rdata; sel = 0;
    end
  endtask

  // ---- the CPU: takes what has arrived, sends what is to be sent
  logic [7:0] exp_con[$], exp_out[$], todo[$];      // due at the CPU, due at the PC, still to be written
  bit lossy = 0, reading = 1, overrun_seen = 0;
  int n_in = 0, n_out = 0;
  initial forever begin
    if (rst || drst) begin @(negedge clk); continue; end
    access(0, 1);
    if (got[3] && !rst && !drst) begin overrun_seen = 1; access(1, 1, 32'h8); access(0, 1); end
    if (got[0] && reading && !rst && !drst) begin
      access(0, 0);
      if (!lossy) begin
        if (exp_con.size() == 0) $fatal(1, "the CPU got %h, which was not due", got[7:0]);
        if (got[7:0] !== exp_con[0]) $fatal(1, "the CPU got %h, want %h", got[7:0], exp_con[0]);
        void'(exp_con.pop_front()); n_in++;
      end
      access(0, 1);
    end
    if (todo.size() != 0 && got[1] && !rst && !drst) begin
      logic [7:0] v; v = todo.pop_front(); exp_out.push_back(v); access(1, 0, {24'd0, v});
    end
    repeat ($urandom_range(100)) @(negedge clk);
  end

  // ---- the model of the line, fed with the bytes as the PC sends them
  bit m_framed = 0, m_in = 0, m_have = 0, m_armed = 0, bad_unknown = 0;
  int m_held = 0, m_bad = 0, m_lost = 0, want_hello = 0, want_bye = 0;
  logic [7:0] fr[$];
  logic [55:0] m_keys = 0; logic [7:0] m_btn = 0, m_wl = 0; logic [15:0] m_xl = 0, m_yl = 0;
  longint m_sx = 0, m_sy = 0, m_sw = 0;
  realtime t_byte = 0, t_good = 0, t_input = 0;
  int n_good = 0, n_release = 0, n_plain = 0, n_clip = 0, n_wrap = 0, n_reset = 0, n_answer = 0, n_held = 0;
  localparam logic [7:0] HELLO[7] = '{8'h10, 8'h20, 8'h02, 8'h01, 8'h00, 8'hEE, 8'hDF};

  function automatic logic [15:0] crc(logic [7:0] s[$], int n);
    logic [15:0] c; c = 16'hFFFF;
    for (int i = 0; i < n; i++) begin
      c ^= {s[i], 8'd0};
      repeat (8) c = c[15] ? {c[14:0], 1'b0} ^ 16'h1021 : {c[14:0], 1'b0};
    end
    return c;
  endfunction
  function automatic int cut(int v);
    if (v > 2047 || v < -2047) begin n_clip++; return v > 0 ? 2047 : -2047; end
    return v;
  endfunction
  // what time alone does. The model acts just before the circuit can; steps keep clear of the boundaries.
  function automatic void expire;
    realtime now; now = $realtime;
    if (now - t_byte > 49.8 * UNIT) begin
      for (int i = 0; i < m_held; i++) exp_con.push_back(HELLO[i]);
      if (m_held != 0) n_held++;
      m_held = 0;
      if (m_in) begin m_in = 0; fr.delete(); m_bad++; end
    end
    if (m_framed && now - t_good > T3 - 0.2 * UNIT) begin m_framed = 0; m_in = 0; fr.delete(); want_hello = 0; want_bye = 0; n_plain++; end
    if (m_armed && now - t_input > T1 - 0.2 * UNIT) begin m_armed = 0; m_keys = 0; m_btn = 0; n_release++; end
  endfunction
  initial forever begin #(UNIT / 5); expire(); end

  function automatic void frame_done;
    logic [7:0] code; int len, dx, dy; bit ok;
    code = fr[0]; len = int'(fr[1]);
    ok = crc(fr, len + 2) == {fr[len + 2], fr[len + 3]};
    if (ok && code == 8'h20 && len == 2 && fr[2] == 1 && fr[3] == 0) begin want_hello = 1; want_bye = 0; t_good = $realtime; n_good++; end
    else if (ok && code == 8'h22 && len == 1 && fr[2] == 0) begin want_bye = 1; t_good = $realtime; n_good++; end
    else if (ok && code == 8'h21 && len == 13) begin
      logic [15:0] x, y; logic [7:0] w;
      x = {fr[10], fr[11]}; y = {fr[12], fr[13]}; w = fr[14];
      t_good = $realtime; t_input = $realtime; n_good++;
      m_keys = {fr[2], fr[3], fr[4], fr[5], fr[6], fr[7], fr[8]}; m_btn = fr[9];
      if (m_have) begin
        dx = cut(int'($signed(x - m_xl))); dy = cut(int'($signed(y - m_yl)));
        m_sx += dx; m_sy += dy; m_sw += int'($signed(w - m_wl));
        if (x < m_xl && dx > 0 || x > m_xl && dx < 0) n_wrap++;
      end
      m_xl = x; m_yl = y; m_wl = w; m_have = 1; m_armed = 1;
    end else m_bad++;
    m_in = 0; fr.delete();
  endfunction
  function automatic void model_byte(logic [7:0] v);
    realtime gap; gap = $realtime - t_byte;
    if ((m_in || m_held != 0) && !lossy && gap > 45 * UNIT && gap < 60 * UNIT) $fatal(1, "bench: a pause of %0.1f units is ambiguous", gap / UNIT);
    expire(); t_byte = $realtime;
    if (!m_framed) begin
      if (v == HELLO[m_held]) begin
        m_held++;
        if (m_held == 7) begin m_held = 0; m_framed = 1; m_have = 0; want_hello = 1; t_good = $realtime; n_good++; end
        return;
      end
      if (m_held != 0) begin
        for (int i = 0; i < m_held; i++) exp_con.push_back(HELLO[i]);
        m_held = 0; n_held++;
        if (v == HELLO[0]) begin m_held = 1; return; end
      end
      exp_con.push_back(v);
    end else if (!m_in) begin
      if (v == 8'h10) m_in = 1; else exp_con.push_back(v);
    end else begin
      fr.push_back(v);
      if (fr.size() == 1) begin
        if (v == 8'h10) begin exp_con.push_back(v); m_in = 0; fr.delete(); end
        else if (v < 8'h20 || v > 8'h7F) begin m_bad++; m_in = 0; fr.delete(); end
      end else if (fr.size() == 2) begin
        if (v == 0 || v > 64) begin m_bad++; m_in = 0; fr.delete(); end
      end else if (fr.size() == int'(fr[1]) + 4) frame_done();
    end
  endfunction

  // ---- the PC's sender
  task automatic pc_byte(logic [7:0] v);
    rxd = 0; #BIT;
    for (int i = 0; i < 8; i++) begin rxd = v[i]; #BIT; end
    model_byte(v);                                  // the circuit has the byte in the middle of the stop bit
    rxd = 1; #BIT;
  endtask

  // ---- the PC's receiver
  bit pc_framed = 0;
  int pstate = 0, starts = 0, sent_hello = 0, sent_bye = 0;
  logic [7:0] ans[$];
  realtime t_out = 0;
  function automatic void pc_console(logic [7:0] v);
    if (exp_out.size() == 0) $fatal(1, "the PC got %h, which was not due", v);
    if (v !== exp_out[0]) $fatal(1, "the PC got %h, want %h", v, exp_out[0]);
    void'(exp_out.pop_front()); n_out++;
  endfunction
  function automatic void pc_answer;
    int len; len = int'(ans[1]);
    if (crc(ans, len + 2) != {ans[len + 2], ans[len + 3]}) $fatal(1, "answer %h with a wrong CRC", ans[0]);
    n_answer++;
    if (ans[0] == 8'h20) begin
      if (want_hello == 0) $fatal(1, "an answer to HELLO that was not due");
      if (len != 6 || ans[2] != 1 || ans[3] != MACHINE) $fatal(1, "HELLO answer: version %h machine %h", ans[2], ans[3]);
      if (bad_unknown) begin m_bad = int'({ans[4], ans[5]}); bad_unknown = 0; end
      if ({ans[4], ans[5]} !== 16'(m_bad)) $fatal(1, "bad frames %0d, want %0d", {ans[4], ans[5]}, m_bad);
      if ({ans[6], ans[7]} !== 16'(m_lost)) $fatal(1, "lost bytes %0d, want %0d", {ans[6], ans[7]}, m_lost);
      want_hello = 0; sent_hello++; pc_framed = 1;
    end else begin
      if (want_bye == 0) $fatal(1, "an answer to BYE that was not due");
      if (len != 1 || ans[2] != 0) $fatal(1, "BYE answer");
      want_bye = 0; sent_bye++; pc_framed = 0; m_framed = 0; m_in = 0; fr.delete();
    end
  endfunction
  function automatic void pc_parse(logic [7:0] v);
    case (pstate)
      0: if (v == 8'h10) pstate = 1; else pc_console(v);
      1: if ((v == 8'h20 && want_hello != 0) || (v == 8'h22 && want_bye != 0)) begin pstate = 2; ans.delete(); ans.push_back(v); end
         else if (pc_framed) begin
           if (v != 8'h10) $fatal(1, "DLE %h on a framed line", v);
           pc_console(v); pstate = 0;
         end else begin pc_console(8'h10); pstate = 0; pc_parse(v); end
      default: begin
        ans.push_back(v);
        if (ans.size() > 2 && ans.size() == int'(ans[1]) + 4) begin pstate = 0; pc_answer(); end
      end
    endcase
  endfunction
  initial forever begin
    logic [7:0] v;
    @(negedge txd); starts++; #(BIT * 1.5);
    for (int i = 0; i < 8; i++) begin v[i] = txd; #BIT; end
    t_out = $realtime;
    if (!lossy) begin if (!txd) $fatal(1, "no stop bit"); pc_parse(v); end
  end

  // ---- the reports
  logic [55:0] r_keys = 0; logic [7:0] r_btn = 0; longint r_sx = 0, r_sy = 0, r_sw = 0;
  always @(posedge clk) begin
    if (kbd_report) r_keys <= {kbd_modifiers, kbd_keys};
    if (mouse_report) begin
      r_btn <= mouse_btn; r_sx <= r_sx + longint'($signed(mouse_dx)); r_sy <= r_sy + longint'($signed(mouse_dy));
      r_sw <= r_sw + longint'($signed(mouse_wheel));
    end
  end

  // ---- checks between steps
  task automatic wait_units(real n); #(n * UNIT); endtask
  // what is due has come, and the state is the model's
  task automatic settle(string where);
    realtime t; t = $realtime;
    forever begin
      expire();
      if (exp_con.size() == 0 && want_hello == 0 && want_bye == 0) break;
      if ($realtime - t > 10 * UNIT + 400 * BIT)
        $fatal(1, "%s: still due: %0d bytes at the CPU, answers %0d %0d", where, exp_con.size(), want_hello, want_bye);
      #(UNIT / 10);
    end
    #(2 * BIT); @(negedge clk);                     // the sender's stop bit ends after the PC has the byte
    if (r_keys !== m_keys || r_btn !== m_btn) $fatal(1, "%s: keys %h buttons %h, want %h %h", where, r_keys, r_btn, m_keys, m_btn);
    if (r_sx != m_sx || r_sy != m_sy || r_sw != m_sw)
      $fatal(1, "%s: sums %0d %0d %0d, want %0d %0d %0d", where, r_sx, r_sy, r_sw, m_sx, m_sy, m_sw);
    if (attached !== m_framed) $fatal(1, "%s: attached %b, want %b", where, attached, m_framed);
  endtask
  // everything the CPU wrote is at the PC, and the line is quiet
  task automatic flush_out;
    realtime t; t = $realtime;
    while (todo.size() != 0 || exp_out.size() > (pstate == 1 ? 1 : 0) || $realtime - t_out < 3 * BIT) begin
      if ($realtime - t > 40 * UNIT + 400 * BIT + 12 * BIT * todo.size()) $fatal(1, "bytes never reach the PC: %0d %0d", todo.size(), exp_out.size());
      #BIT;
    end
    if (pstate == 1 && !pc_framed) begin pstate = 0; pc_console(8'h10); end
  endtask

  // ---- frames from the PC
  typedef logic [7:0] bytes_t[$];
  function automatic bytes_t frame(logic [7:0] code, bytes_t data, int len = -1);
    bytes_t f, o; logic [15:0] c;
    f = {code, 8'(len < 0 ? data.size() : len)};
    foreach (data[i]) f.push_back(data[i]);
    c = crc(f, f.size());
    o = {8'h10};
    foreach (f[i]) o.push_back(f[i]);
    o.push_back(c[15:8]); o.push_back(c[7:0]);
    return o;
  endfunction
  function automatic bytes_t hello_frame; return frame(8'h20, '{8'd1, 8'd0}); endfunction
  function automatic bytes_t bye_frame; return frame(8'h22, '{8'd0}); endfunction
  function automatic bytes_t input_frame(logic [55:0] keys, logic [7:0] btn, logic [15:0] x, logic [15:0] y, logic [7:0] w);
    return frame(8'h21, '{keys[55:48], keys[47:40], keys[39:32], keys[31:24], keys[23:16], keys[15:8], keys[7:0], btn,
                          x[15:8], x[7:0], y[15:8], y[7:0], w});
  endfunction
  task automatic send(bytes_t s, int pause_at = -1, real units = 0);
    foreach (s[i]) begin
      if (i == pause_at) wait_units(units);
      pc_byte(s[i]);
    end
  endtask
  // lost, changed, doubled bytes and pauses
  task automatic send_damaged(bytes_t s);
    int i, at; i = $urandom_range(s.size() - 1); at = -1;
    case ($urandom_range(19))
      0: s.delete(i);
      1: s[i] ^= 8'(1 << $urandom_range(7));
      2: s[i] = $urandom_range(2) == 0 ? 8'h10 : 8'($urandom);
      3: s.insert(i, s[i]);
      4: at = i;
      default: ;
    endcase
    if (at >= 0) send(s, at, $urandom_range(1) != 0 ? 75 + $urandom_range(40) : $urandom_range(20));
    else send(s);
  endtask

  // ---- what the PC means to say
  logic [55:0] p_keys = 0; logic [7:0] p_btn = 0, p_w = 0; logic [15:0] p_x = 0, p_y = 0;
  function automatic logic [7:0] some_byte;
    case ($urandom_range(9))
      0, 1, 2: return 8'h10;
      3: return 8'h20;
      4: return 8'h02;
      default: return 8'($urandom);
    endcase
  endfunction
  function automatic logic [7:0] out_byte;          // the CPU never writes 20 or 22, so the PC knows an answer
    logic [7:0] v; v = $urandom_range(3) == 0 ? 8'h10 : 8'($urandom);
    return v == 8'h20 || v == 8'h22 ? 8'h21 : v;
  endfunction
  function automatic void move(bit small_only);
    if ($urandom_range(2) == 0) p_keys = $urandom_range(5) == 0 ? 56'd0 : {8'($urandom), 16'($urandom), 32'($urandom)};
    if ($urandom_range(2) == 0) p_btn = 8'($urandom_range(7));
    if (!small_only && $urandom_range(5) == 0) begin p_x = 16'($urandom); p_y += $urandom_range(1) != 0 ? 16'd2047 : -16'sd2048; end
    else begin p_x += 16'($urandom_range(600)) - 16'd300; p_y += 16'($urandom_range(40)) - 16'd20; end
    p_w = small_only ? p_w + 8'($urandom_range(6)) - 8'd3 : 8'($urandom_range(2) == 0 ? $urandom : p_w);
  endfunction
  task automatic good_input(bit small_only = 0);
    move(small_only); send(input_frame(p_keys, p_btn, p_x, p_y, p_w));
  endtask

  task automatic cpu_sends(int n);
    repeat (n) todo.push_back(out_byte());
  endtask
  task automatic say_hello;
    send(hello_frame()); settle("HELLO");
  endtask

  // ---- RESET at a random moment while both directions are busy. A byte under way may be lost; the mode may not change.
  task automatic reset_episode;
    bit was;
    // a frame the circuit loses must not make the next movement cut off for one side only: start near
    if (m_framed) begin good_input(1); settle("before RESET"); end
    was = m_framed; flush_out(); lossy = 1;
    cpu_sends($urandom_range(12));
    fork
      begin
        repeat (2 + $urandom_range(3)) begin
          if (!m_framed) send('{some_byte(), 8'h41, 8'h10, 8'h20, 8'h02});
          else if ($urandom_range(1) != 0) good_input(1);
          else send('{8'h41, 8'h10, 8'h10, 8'h42});
        end
      end
      begin
        #($urandom_range(40) * BIT + $urandom_range(1000));
        @(negedge clk); if (KIND == 1 && $urandom_range(1) != 0) drst = 1; else rst = 1;
        repeat (1 + $urandom_range(3000)) @(negedge clk);
        rst = 0; drst = 0; n_reset++;
      end
    join
    todo.delete(); wait_units(120);
    // whatever was due is gone or has come
    exp_con.delete(); exp_out.delete(); pstate = 0; ans.delete(); repeat (2000) @(negedge clk);
    lossy = 0; bad_unknown = 1;
    if (attached !== was || m_framed !== was) $fatal(1, "RESET changed the mode");
    if (was) begin good_input(1); settle("after RESET"); end
    else begin r_keys = m_keys; say_hello(); good_input(1); settle("after RESET, plain"); end
  endtask

  // ---- directed cases
  task automatic timers;
    int c;
    // a lone Ctrl-P is held for 50 ms and then arrives
    c = n_in; pc_byte(8'h10); wait_units(45);
    if (n_in != c) $fatal(1, "Ctrl-P came before 50 ms");
    wait_units(12); if (n_in != c + 1) $fatal(1, "Ctrl-P did not come after 50 ms");
    say_hello(); p_keys = 56'h02_04_00_00_00_00_00; p_btn = 1; send(input_frame(p_keys, p_btn, 100, 200, 3));
    settle("first INPUT");
    // 1 s without INPUT releases
    wait_units(970); if (r_keys !== p_keys || r_btn !== 1) $fatal(1, "released before 1 s");
    wait_units(40); settle("release"); if (r_keys !== 0 || r_btn !== 0) $fatal(1, "not released after 1 s");
    // 3 s without a good frame make the line plain
    wait_units(1940); if (!attached) $fatal(1, "plain before 3 s");
    wait_units(60); pc_framed = 0; settle("3 s"); if (attached) $fatal(1, "still framed after 3 s");
    // bad frames do not keep it framed
    say_hello(); wait_units(2000);
    begin bytes_t f; f = input_frame(0, 0, 0, 0, 0); f[f.size()-1] ^= 1; send(f); end
    wait_units(1100); pc_framed = 0; settle("3 s after a bad frame");
  endtask

  task automatic directed;
    int c;
    // plain: every byte passes, both ways
    for (int i = 0; i < 256; i++) begin pc_byte(8'(i)); todo.push_back(8'(i)); end
    settle("plain binary"); flush_out();
    timers();
    // near HELLO: held back and given out byte for byte
    send('{8'h10, 8'h10, 8'h20, 8'h02, 8'h01, 8'h00, 8'hEE, 8'h00}); settle("10 10 20");
    for (int n = 1; n < 7; n++) begin
      bytes_t s; s = {};
      for (int i = 0; i < n; i++) s.push_back(HELLO[i]);
      s.push_back(8'h41); send(s); settle("prefix");
      s[n] = 8'h10; send(s); wait_units(75); settle("prefix and 10");
      s.delete(n); send(s); wait_units(75); settle("prefix and pause");
    end
    if (attached) $fatal(1, "attached without HELLO");
    // HELLO with a short pause inside, on a line with output running
    cpu_sends(40); repeat (40) todo.push_back(8'h10);
    send(hello_frame(), 3, 30); settle("HELLO"); cpu_sends(30);
    // the first INPUT only sets the counters, also after a second HELLO
    p_x = 16'h1234; p_y = 16'hFFF0; p_w = 8'h7F; p_keys = 56'h00_1D_00_00_00_00_00; p_btn = 2;
    send(input_frame(p_keys, p_btn, p_x, p_y, p_w)); settle("first INPUT"); say_hello();
    p_x += 16'd5; p_y += 16'd40; p_w += 8'd2; send(input_frame(p_keys, p_btn, p_x, p_y, p_w)); settle("second INPUT");
    if (r_sx != 5 || r_sy != 40 || r_sw != 2) $fatal(1, "movement %0d %0d %0d across a wrap", r_sx, r_sy, r_sw);
    // more than 2047 is cut off
    p_x += 16'd2047; p_y -= 16'd2047; send(input_frame(p_keys, p_btn, p_x, p_y, p_w)); settle("2047");
    p_x += 16'd2048; p_y -= 16'd2048; send(input_frame(p_keys, p_btn, p_x, p_y, p_w)); settle("2048");
    p_x += 16'd30000; p_y -= 16'd5000; send(input_frame(p_keys, p_btn, p_x, p_y, p_w)); settle("far");
    // 10 in console data, both ways, between frames
    repeat (6) begin
      cpu_sends(5); todo.push_back(8'h10); todo.push_back(8'h10);
      send('{8'h10, 8'h10, 8'h41, 8'h10, 8'h10, 8'h10, 8'h10}); good_input();
      settle("10 as console byte");
    end
    // frames that are dropped: wrong CRC, unknown code, reserved code, wrong length, wrong content, not a frame
    begin
      bytes_t f, data;
      f = input_frame(56'h1, 0, 0, 0, 0); f[f.size()-1] ^= 1; send(f);
      send(frame(8'h33, '{8'h10, 8'h10, 8'h41})); send(frame(8'h7F, '{8'h10})); send(frame(8'h21, '{8'h1, 8'h2}));
      send(frame(8'h20, '{8'd2, 8'd0})); send(frame(8'h22, '{8'd1}));
      data = {}; repeat (64) data.push_back(8'h10); send(frame(8'h40, data));
      send('{8'h10, 8'h21, 8'h00}); send('{8'h10, 8'h21, 8'd65}); send('{8'h10, 8'h05}); send('{8'h10, 8'h80});
      settle("dropped frames");
    end
    // a pause of 50 ms gives a frame up; the rest is console again. A shorter one does not
    good_input(); move(0); send(input_frame(p_keys, p_btn, p_x, p_y, p_w), 6, 75); settle("long pause");
    move(0); send(input_frame(p_keys, p_btn, p_x, p_y, p_w), 6, 35); settle("short pause");
    say_hello();
    // BYE: plain after the answer's last byte, output running
    repeat (20) todo.push_back(8'h10);
    send(bye_frame()); c = sent_bye; settle("BYE"); if (sent_bye == c && want_bye != 0) $fatal(1, "no answer to BYE");
    repeat (10) todo.push_back(8'h10);
    send('{8'h10, 8'h41, 8'h10, 8'h10}); wait_units(75); settle("after BYE"); flush_out();
    // a full receive FIFO: released bytes are lost and counted like received ones
    reading = 0; overrun_seen = 0; wait_units(1);
    for (int i = 0; i < DEPTH - 2; i++) pc_byte(8'h41);
    send('{8'h10, 8'h20, 8'h02, 8'h01, 8'h42});
    repeat (3) void'(exp_con.pop_back());
    m_lost += 3; wait_units(2); reading = 1; settle("overrun");
    if (!overrun_seen) $fatal(1, "no overrun");
    say_hello(); flush_out();
    // a reset of the port during an answer: nothing of it follows, and the next is whole
    for (int k = 0; k < 11; k++) for (int bye = 0; bye < 2; bye++) begin
      if (bye && k > 5) continue;
      if (!m_framed) say_hello();
      flush_out(); lossy = 1;
      c = starts; send(bye ? bye_frame() : hello_frame());
      while (starts < c + k + 1) @(negedge clk);
      #($urandom_range(8) * BIT + 100); @(negedge clk); rst = 1; repeat (20) @(negedge clk); rst = 0;
      c = starts; #(30 * BIT);
      if (starts != c) $fatal(1, "an answer goes on after a reset of the port, byte %0d", k);
      want_hello = 0; want_bye = 0; pstate = 0; lossy = 0;
      if (bye) begin m_framed = 0; pc_framed = 0; end
      good_input(1); if (bye) say_hello(); else settle("after a cut answer");
      good_input(1); say_hello();
    end
  endtask

  // ---- random steps
  task automatic random_steps(int steps);
    for (int i = 0; i < steps; i++) begin
      expire();
      // keep clear of the ends of the 1 s and the 3 s: refresh or wait them out
      if ((m_armed && $realtime - t_input > T1 / 2) || (m_framed && $realtime - t_good > T3 / 2)) begin
        if (m_framed && $urandom_range(3) != 0) good_input();
        else begin
          flush_out();
          if (m_armed) begin while ($realtime < t_input + 1.1 * T1) wait_units(10); end
          else begin while ($realtime < t_good + 1.05 * T3) wait_units(50); pc_framed = 0; end
        end
        settle("refresh");
      end
      if ($urandom_range(2) == 0) cpu_sends($urandom_range(8));
      case ($urandom_range(15))
        0, 1, 2, 3: begin move(0); send_damaged(input_frame(p_keys, p_btn, p_x, p_y, p_w)); end
        4: repeat (1 + $urandom_range(8)) begin
             logic [7:0] v; v = some_byte();
             if (m_framed && v == 8'h10) send('{v, v}); else pc_byte(v);
           end
        5: begin
             bytes_t s; int n; s = {};
             if ($urandom_range(2) == 0) s.push_back(8'h10);
             n = 1 + $urandom_range(5);
             for (int k = 0; k < n; k++) s.push_back(HELLO[k]);
             if ($urandom_range(1) != 0) s.push_back(some_byte());
             send(s);
             if ($urandom_range(2) == 0) wait_units(75 + $urandom_range(30));
           end
        6, 7: send_damaged(hello_frame());
        8: if ($urandom_range(2) == 0) send_damaged(bye_frame());
        9: begin
             bytes_t data; int n; data = {}; n = 1 + $urandom_range($urandom_range(9) == 0 ? 63 : 7);
             repeat (n) data.push_back(some_byte());
             send_damaged(frame($urandom_range(3) == 0 ? 8'($urandom) : 8'($urandom_range(95) + 32), data,
                                $urandom_range(9) == 0 ? int'($urandom_range(255)) : -1));
           end
        10: wait_units($urandom_range(1) != 0 ? 75 + $urandom_range(100) : $urandom_range(20));
        11: if ($urandom_range(7) == 0) begin
              flush_out(); wait_units(1200); settle("silence of 1 s");
              if ($urandom_range(1) != 0) begin wait_units(2000); pc_framed = 0; settle("silence of 3 s"); end
            end
        12: if ($urandom_range(1) == 0) begin settle("before RESET"); reset_episode(); end
        13: say_hello();
        default: good_input();
      endcase
      // an answer comes before the PC goes on
      if (want_hello != 0 || want_bye != 0) settle("answer");
      else if ($urandom_range(3) == 0) settle("step");
      if (todo.size() > 40) flush_out();
    end
    wait_units(75); settle("end"); flush_out();
  endtask

  int seed, steps;
  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("steps=%d", steps)) steps = 600;
    void'($urandom(seed));
    repeat (10) @(negedge clk); rst = 0; repeat (10) @(negedge clk);
    t_byte = $realtime;
    if ($test$plusargs("timers")) timers();
    else begin directed(); random_steps(steps); end
    if (!$test$plusargs("timers") && steps >= 500 && (n_release < 2 || n_plain < 2 || n_held < 3 || n_clip == 0 || n_wrap == 0 || n_reset < 3))
      $fatal(1, "bench: a case was not reached");
    $display("PASS host_link %s %0.2f MHz seed=%0d: %0d bytes to the CPU, %0d to the PC, %0d good frames, %0d bad, %0d answers, %0d releases, %0d times plain, %0d held back, %0d clipped, %0d wraps, %0d resets",
      KIND == 0 ? "uart" : "serial", HZ / 1.0e6, seed, n_in, n_out, n_good, m_bad, n_answer, n_release, n_plain, n_held, n_clip, n_wrap, n_reset);
    $finish;
  end
  initial begin #300s; $fatal(1, "timeout"); end
endmodule
