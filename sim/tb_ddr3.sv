// ddr3_bridge against a model of the controller's user side. Contract: docs/memory/ddr3.md, Acceptance 1 and 2.
// TESTER=0: random traffic against a reference memory. +seed +n +cpu=<clock in ps> +mode
//   mode 0: controller always ready, fixed latency, the latency target checked
//   mode 1: random ready, refresh pauses, latency 15 to 200 clocks, system resets
//   mode 2: as 1, and calibration lost (nothing may be dropped) and power-on resets
// TESTER=1: ddr3_tester with small sizes, its text read from the serial line. +inject=k
//   0: none; 1: one bit of every 97th read flipped; 2: writes lost; 3: an address bit ignored; 4: mask ignored; 5: a read unanswered;
//   6: calibration lost once
`timescale 1ps/1ps
module tb_ddr3 #(parameter bit TESTER = 0);
  localparam int TD = 10000, DIV = 4, CW = 64;  // CW: the bridge's calibration wait here
  int seed = 1, mode = 1, n = 30000, tc = 40000, inject = 0;
  logic clk = 0, dclk = 0;
  initial begin
    void'($value$plusargs("seed=%d", seed)); void'($value$plusargs("mode=%d", mode)); void'($value$plusargs("n=%d", n));
    void'($value$plusargs("cpu=%d", tc)); void'($value$plusargs("inject=%d", inject)); void'($urandom(seed));
    fork
      begin #($urandom_range(tc)); forever #(tc / 2) clk = !clk; end
      begin #($urandom_range(TD)); forever #(TD / 2) dclk = !dclk; end
    join
  end

  logic m_reset = 1, rst_n = 0, calibrated, lost, m_valid, m_write, m_ready, m_rvalid;
  logic [26:5] m_addr; logic [255:0] m_wdata, m_rdata; logic [31:0] m_be;
  logic init_calib_complete = 0, cmd_ready = 0, wr_data_rdy = 0, rd_data_valid = 0, cmd_en, wr_data_en, wr_data_end;
  logic [255:0] rd_data = 0, wr_data; logic [2:0] cmd; logic [28:0] addr; logic [31:0] wr_data_mask;
  ddr3_bridge #(.CALIB_WAIT(CW)) dut(.*);

  function automatic logic [28:0] map(input logic [21:0] l);    // rank 0, bank, row, column
    return {1'b0, l[9:7], 3'b000, l[21:10], l[6:0], 3'b000};
  endfunction
  function automatic logic [255:0] random_line();
    for (int i = 0; i < 8; i++) random_line[32*i +: 32] = $urandom;
  endfunction
  function automatic logic [255:0] fresh(input logic [28:0] a);  // contents before the first write
    for (int i = 0; i < 8; i++) fresh[32*i +: 32] = (32'(a) + 32'(i)) * 32'h9E3779B1;
  endfunction

  // ---- model of the controller
  logic [255:0] memory [int];
  function automatic logic [255:0] peek(input logic [28:0] a);
    return memory.exists(int'(a)) ? memory[int'(a)] : fresh(a);
  endfunction
  typedef struct { logic write; logic [21:0] line; logic [31:0] be; logic [255:0] data; } req_t;
  req_t issued [$];                               // taken by the bridge, not yet given to the controller
  logic [255:0] fly_data [$]; longint fly_due [$];
  longint dcyc = 0, refresh_at = 500, refresh_end = 0, calib_at = 100, last_cmd = 0, last_data = 0;
  longint t_cmd = 0, t_data = 0, t_accept = 0;
  int reads_given = 0, writes_given = 0, corrupted = 0, pauses = 0, queue_full = 0;
  bit lose = 0, been_up = 0, dropped = 0;         // been_up: calibration has held CW clocks; dropped: and went away
  int stable = 0, breaks = 0;

  always @(negedge dclk) begin
    dcyc++;
    // calibration comes and goes a few times before it holds, and may be lost later
    if (!rst_n) begin
      init_calib_complete = 0; calib_at = dcyc + 40 + $urandom_range(200); breaks = 1 + $urandom_range(2);
    end else if (lose) begin
      lose = 0;
      if (been_up) begin init_calib_complete = 0; dropped = 1; calib_at = dcyc + 20 + $urandom_range(300); end
    end else if (dcyc >= calib_at) begin
      if (!been_up && breaks != 0 && stable >= CW * 3 / 4) begin
        init_calib_complete = 0; breaks--; calib_at = dcyc + 2 + $urandom_range(20);
      end else init_calib_complete = 1;
    end
    if (dcyc >= refresh_at) begin                  // now and then a long one
      refresh_end = dcyc + ($urandom_range(9) == 0 ? 300 + $urandom_range(500) : 20 + $urandom_range(80));
      refresh_at = refresh_end + 100 + $urandom_range(900); pauses++;
    end
    cmd_ready = init_calib_complete && (mode == 0 || (dcyc >= refresh_end && $urandom_range(3) != 0));
    wr_data_rdy = init_calib_complete && (mode == 0 || (dcyc >= refresh_end && $urandom_range(2) != 0));
    rd_data_valid = 0; rd_data = random_line();
    // answers in order; none while refreshing, so they come in a row afterwards
    if (init_calib_complete && fly_due.size() != 0 && fly_due[0] <= dcyc && (mode == 0 || dcyc >= refresh_end)) begin
      rd_data_valid = 1; rd_data = fly_data.pop_front(); void'(fly_due.pop_front());
    end
  end

  logic cmd_before = 0;
  always @(posedge dclk) begin
    if (rd_data_valid) t_data = $time;
    if (!rst_n) begin stable = 0; been_up = 0; dropped = 0; end
    else begin
      stable = init_calib_complete ? stable + 1 : 0;
      if (stable >= CW) been_up = 1;
    end
    if (cmd_en && cmd_before) $fatal(1, "cmd_en in two clocks in a row");
    cmd_before <= cmd_en;
    if (!rst_n) begin fly_data.delete(); fly_due.delete(); end
    else if (cmd_en) begin
      logic [255:0] v; longint due; req_t r;
      if (!been_up) $fatal(1, "command before calibration");
      if (!cmd_ready) $fatal(1, "command while cmd_ready is low");
      if (cmd != 3'b000 && cmd != 3'b001) $fatal(1, "command %b", cmd);
      if (cmd == 0 && !wr_data_rdy) $fatal(1, "write while wr_data_rdy is low");
      if ((cmd == 0) !== wr_data_en || wr_data_end !== wr_data_en) $fatal(1, "write data not with the command");
      t_cmd = $time;
      if (!TESTER) begin
        if (issued.size() == 0) $fatal(1, "a command nobody asked for");
        r = issued.pop_front();
        if (r.write !== (cmd == 0) || addr !== map(r.line)) $fatal(1, "command %b %h for %b line %h", cmd, addr, r.write, r.line);
        if (cmd == 0 && (wr_data_mask !== ~r.be || wr_data !== r.data)) $fatal(1, "mask or data of a write, line %h", r.line);
      end
      begin
        logic [28:0] a;
        a = inject == 3 ? addr & ~(29'd1 << 8) : addr;
        if (cmd == 0) begin
          writes_given++;
          v = peek(a);
          for (int i = 0; i < 32; i++) if (!wr_data_mask[i] || inject == 4) v[8*i +: 8] = wr_data[8*i +: 8];
          if (!(inject == 2 && writes_given % 97 == 0)) memory[int'(a)] = v;
        end else begin
          reads_given++;
          if (fly_due.size() >= 8) $fatal(1, "ninth read at the controller");
          v = peek(a);
          if (inject == 1 && reads_given % 97 == 0) begin
            int b;                                  // drawn once: Verilator may evaluate an index twice
            b = $urandom_range(255); v[b] = !v[b]; corrupted++;
          end
          due = dcyc + (mode == 0 ? 20 : 15 + $urandom_range(185));
          if (fly_due.size() != 0 && fly_due[$] >= due) due = fly_due[$] + 1;
          if (!(inject == 5 && reads_given == 700)) begin fly_data.push_back(v); fly_due.push_back(due); end
        end
      end
    end else if (wr_data_en) $fatal(1, "write data without a command");
  end

  // ---- what crosses must change one bit at a time
  logic [2:0] p_wg = 0, p_rg = 0; logic [3:0] p_ag = 0;
  always @(posedge clk) begin
    if (dut.c_rst_n && $countones(dut.req_wgray ^ p_wg) > 1) $fatal(1, "request write pointer is not Gray coded");
    p_wg <= dut.c_rst_n ? dut.req_wgray : 3'd0;
  end
  always @(posedge dclk) begin
    if (dut.d_rst_n && $countones(dut.req_rgray ^ p_rg) > 1) $fatal(1, "request read pointer is not Gray coded");
    if (dut.d_rst_n && $countones(dut.ans_wgray ^ p_ag) > 1) $fatal(1, "answer pointer is not Gray coded");
    p_rg <= dut.d_rst_n ? dut.req_rgray : 3'd0;
    p_ag <= dut.d_rst_n ? dut.ans_wgray : 4'd0;
  end

  if (!TESTER) begin : random_traffic
    logic [255:0] reference [int]; int touched [$]; logic [255:0] expected [$];
    logic [21:0] hot [48];
    int cyc = 0, total = 0, answers = 0, rate = 80, resets = 0, busy_resets = 0, losses = 0, pors = 0, eight = 0;
    int reset_left = 20, write_pct = 50, quiet = 0, lat_checked = 0;
    bit after_reset = 0, taken = 0, was_calibrated = 0;
    int since_drop = 0, since_por = 0;
    longint d_in_flight; int idle_for = 0;

    function automatic logic [255:0] ref_peek(input logic [21:0] l);
      return reference.exists(int'(l)) ? reference[int'(l)] : fresh(map(l));
    endfunction

    initial begin
      for (int i = 0; i < 48; i++) hot[i] = i < 22 ? 22'd1 << i : 22'($urandom);
      m_valid = 0; m_write = 0; m_addr = 0; m_wdata = 0; m_be = 0;
    end

    // inputs change on the falling edge, everything is checked on the rising edge
    always @(negedge clk) begin
      if (cyc < 3) rst_n = 0;
      else if (mode == 2 && $urandom_range(3999) == 0) begin rst_n = 0; pors++; end
      else rst_n = 1;
      if (mode == 2 && calibrated && $urandom_range(999) == 0) begin lose = 1; losses++; end
      if (mode != 0 && reset_left == 0 && calibrated && $urandom_range(299) == 0 && total < n) begin
        reset_left = 32 + $urandom_range(60); resets++;
        if (expected.size() != 0) busy_resets++;
      end
      m_reset = reset_left != 0;
      if (reset_left != 0) reset_left--;
      if (cyc % 1000 == 0) begin
        rate = $urandom_range(2) == 0 ? 100 : 20 + $urandom_range(80);
        write_pct = $urandom_range(3) == 0 ? 5 : 20 + $urandom_range(70);
      end
      if (!m_valid || taken || m_reset) begin
        m_valid = total < n && $urandom_range(99) < rate;
        if (mode == 0) begin                       // one request at a time, far apart
          quiet = m_valid ? quiet + 1 : quiet;
          m_valid = total < n && cyc % 64 == 0;
        end
        m_write = $urandom_range(99) < write_pct;
        m_addr = $urandom_range(9) == 0 ? 22'($urandom) : hot[$urandom_range(47)];
        m_wdata = random_line();
        m_be = $urandom_range(3) == 0 ? '1 : $urandom_range(3) == 0 ? 32'd1 << $urandom_range(31) : $urandom;
      end
    end

    always @(posedge clk) begin
      cyc++;
      taken = m_valid && m_ready;
      if (m_reset && m_ready) $fatal(1, "ready during a system reset");
      since_por = rst_n ? since_por + 1 : 0;
      since_drop = dropped ? since_drop + 1 : 0;
      if (rst_n && calibrated && !been_up) $fatal(1, "ready before calibration had held");
      if (was_calibrated && !calibrated && since_por > 2000) $fatal(1, "reset without power-on");
      if (lost && !dropped && since_por > 4) $fatal(1, "lost without a loss");
      if (calibrated && !lost && since_drop > 16) $fatal(1, "loss of calibration not shown");
      if (!calibrated) begin                       // after power-on: everything is lost
        if (m_ready) $fatal(1, "ready without calibration");
        issued.delete(); expected.delete(); after_reset = 0;
        if (was_calibrated) begin
          reference.delete();
          foreach (touched[i]) reference[touched[i]] = peek(map(22'(touched[i])));
        end
      end
      was_calibrated = calibrated;
      if (m_rvalid) begin
        logic [255:0] want;
        if (expected.size() == 0) $fatal(1, "answer from nowhere");
        want = expected.pop_front(); answers++;
        if (m_rdata !== want) $fatal(1, "wrong data at cycle %0d: %h, want %h", cyc, m_rdata, want);
        if (mode == 0) begin
          d_in_flight = t_data - t_cmd;
          if ($time - t_accept - d_in_flight > 3 * tc + 6 * TD)
            $fatal(1, "the bridge adds %0d ps to a read", $time - t_accept - d_in_flight);
          lat_checked++;
        end
      end
      if (m_reset) begin expected.delete(); after_reset = 1; end
      if (taken) begin
        req_t r;
        if (!been_up) $fatal(1, "request taken before calibration");
        if (after_reset && (issued.size() != 0 || fly_due.size() != 0))
          $fatal(1, "request taken while older ones are under way");
        after_reset = 0; total++;
        r = '{m_write, m_addr, m_be, m_wdata}; issued.push_back(r);
        if (!reference.exists(int'(m_addr))) begin touched.push_back(int'(m_addr)); reference[int'(m_addr)] = peek(map(m_addr)); end
        if (m_write) begin
          logic [255:0] v;
          v = ref_peek(m_addr);
          for (int i = 0; i < 32; i++) if (m_be[i]) v[8*i +: 8] = m_wdata[8*i +: 8];
          reference[int'(m_addr)] = v;
        end else begin
          t_accept = $time;
          expected.push_back(ref_peek(m_addr));
          if (expected.size() > 8) $fatal(1, "ninth read outstanding");
          if (expected.size() == 8) eight++;
        end
      end
      if (m_valid && !m_ready && calibrated && !m_reset) queue_full++;
      idle_for = taken || m_rvalid || !calibrated ? 0 : idle_for + 1;
      if (idle_for > 20000) $fatal(1, "stuck: %0d requests, %0d unanswered, %0d not given", total, expected.size(), issued.size());
      if (total >= n && !m_valid && expected.size() == 0 && issued.size() == 0 && calibrated && !m_reset) begin
        foreach (touched[i]) if (peek(map(22'(touched[i]))) !== ref_peek(22'(touched[i])))
          $fatal(1, "memory differs at line %h", touched[i]);
        if (mode != 0 && (eight == 0 || queue_full == 0 || pauses == 0 || busy_resets < 3)) $fatal(1, "not covered");
        if (mode == 2 && (losses == 0 || pors == 0)) $fatal(1, "no loss of calibration");
        if (mode == 0 && lat_checked < 100) $fatal(1, "latency not checked");
        $display("PASS ddr3 random seed %0d mode %0d cpu %0d ps: %0d requests, %0d answers, 8 outstanding %0d times, %0d pauses, %0d resets (%0d with reads), %0d calibrations lost, %0d power-on",
          seed, mode, tc, total, answers, eight, pauses, resets, busy_resets, losses, pors);
        $finish;
      end
    end
  end else begin : tester
    localparam int AW = 10;
    logic uart_tx, led; bit lost_line = 0;
    ddr3_tester #(.AW(AW), .MIX_AW(6), .MIX_OPS(1500), .PAUSE(500), .DIV(DIV), .HANG(20000), .FIRST(256))
      test(.clk, .por_n(rst_n), .m_reset, .calibrated, .lost, .m_valid, .m_write, .m_ready, .m_rvalid, .m_addr, .m_wdata,
           .m_be, .m_rdata, .uart_tx, .led);
    int cyc = 0, e_lines = 0, summaries = 0, hellos = 0, reset_at;
    initial reset_at = 3000 + $urandom_range(6000);
    // the tester forgets its errors at a reset; reads from before it are done when the bridge stops dropping
    always @(posedge clk) if (m_reset || dut.drop) corrupted = 0;
    always @(negedge clk) begin
      cyc++;
      rst_n = cyc > 3;
      m_reset = cyc < 40 || (cyc >= reset_at && cyc < reset_at + 40);
      if (inject == 6 && cyc == 30000) lose = 1;
      if (cyc > 3000000) $fatal(1, "no report");
    end

    string line = "";
    always @(posedge m_reset) line = "";
    task automatic take(input string s);
      int a, b, c, d; logic [255:0] want, got; int where;
      $display("| %s", s);
      if (s == "ddr3 test") begin hellos++; e_lines = 0; summaries = 0; lost_line = 0; end
      else if ($sscanf(s, "E %h want %h got %h", where, want, got) == 3) begin
        e_lines++;
        if (inject == 0 || inject == 6) $fatal(1, "error reported without one");
        if (inject == 1 && $countones(want ^ got) != 1) $fatal(1, "report does not show the flipped bit");
      end else if ($sscanf(s, "first errors %d", a) == 1) summaries |= 16;
      else if (s == "calibration lost") lost_line = 1;
      else if ($sscanf(s, "walk errors %d", a) == 1) summaries |= 1;
      else if ($sscanf(s, "fill write %d read %d MB/s errors %d", a, b, c) == 3) begin
        summaries |= 2;
        if (a < 10 || a > 800 || b < 10 || b > 800) $fatal(1, "bandwidth %0d %0d", a, b);
      end else if ($sscanf(s, "mix errors %d", a) == 1) summaries |= 4;
      else if ($sscanf(s, "refresh errors %d", a) == 1) summaries |= 8;
      else if ($sscanf(s, "loop %d errors %d latency %d to %d", a, b, c, d) == 4) begin
        if (summaries != 31 || a != 1 || hellos != 2) $fatal(1, "report incomplete: %0d %0d %0d", summaries, a, hellos);
        if (c < 1 || d < c || d > 2000) $fatal(1, "latency %0d to %0d", c, d);
        if ((inject == 0 || inject == 6) && (b != 0 || e_lines != 0)) $fatal(1, "errors without a fault");
        if (inject == 1 && b != corrupted) $fatal(1, "%0d errors reported, %0d put in", b, corrupted);
        if (inject != 0 && inject != 6 && (b == 0 || e_lines != (b < 10 ? b : 10))) $fatal(1, "%0d errors, %0d lines", b, e_lines);
        if (inject == 6 && !lost_line) $fatal(1, "the loss was not reported");
        if (led !== 1'b1 && inject != 0) $fatal(1, "LED does not show the error");
        $display("PASS ddr3 tester cpu %0d ps inject %0d: %0d errors, %0d put in by bit flips, reset in the middle", tc, inject, b, corrupted);
        $finish;
      end else if ($sscanf(s, "stuck phase %d at %h", a, where) == 2) begin
        if (inject != 5) $fatal(1, "stuck");
        $display("PASS ddr3 tester cpu %0d ps inject 5: stuck reported", tc); $finish;
      end else if ($sscanf(s, "cal us %d", a) == 1) begin
        if (a < 1) $fatal(1, "calibration time %0d", a);
      end else if (s != "") $fatal(1, "unknown line");
    endtask

    initial forever begin                          // the serial line
      logic [7:0] c;
      @(negedge uart_tx);
      repeat (DIV + DIV / 2) @(posedge clk);
      for (int i = 0; i < 8; i++) begin c[i] = uart_tx; repeat (DIV) @(posedge clk); end
      if (m_reset) line = "";
      else if (c == "\n") begin take(line); line = ""; end
      else if (c != "\r") line = {line, string'(c)};
    end
  end
endmodule
