// Three random ports on mem_share against a reference memory. Contract: docs/video/display138.md, acceptance 1.
// +seed=N +n=requests +mode=0: port 0 asks like the display, at most 10 reads and then a pause; +mode=1: all ask hard.
module tb_mem_share;
  localparam int LINES = 64;
  logic clk = 0; always #5 clk = ~clk;
  logic rst_n = 0;
  logic [2:0] s_valid = 0, s_write = 0; wire [2:0] s_ready, s_rvalid;
  logic [2:0][26:5] s_addr = '0; logic [2:0][255:0] s_wdata = '0; logic [2:0][31:0] s_be = '0;
  wire [255:0] s_rdata, m_wdata; wire m_valid, m_write; wire [26:5] m_addr; wire [31:0] m_be;
  logic m_ready = 0, m_rvalid = 0; logic [255:0] m_rdata = '0;
  mem_share dut(.*);

  int seed, mode, n;
  logic [255:0] memory[LINES], refmem[LINES];
  logic [255:0] flying[$]; int due[$];              // the controller's reads
  int owners[$];                                    // reference: who is owed what, in order
  logic [255:0] expected[$];
  int cycle = 0, sent[3], answered[3], total = 0, seen[9];
  int latency = 10, ready_pct = 50, rate[3], burst = 0, pause = 0;
  // waiting
  bit held = 0, had_l2 = 0; int want = 0;        // want: the port that had to be chosen
  logic h_write; logic [26:5] h_addr; logic [255:0] h_wdata; logic [31:0] h_be;
  int others[3], blits, longest[3], alone = 0;

  function automatic logic [255:0] merge(logic [255:0] old, logic [255:0] d, logic [31:0] be);
    for (int i = 0; i < 32; i++) merge[8*i +: 8] = be[i] ? d[8*i +: 8] : old[8*i +: 8];
  endfunction
  function automatic logic [255:0] random_line();
    for (int i = 0; i < 8; i++) random_line[32*i +: 32] = $urandom;
  endfunction

  // Inputs change on the falling edge and are checked on the rising edge.
  logic [2:0] taken = 0;
  always @(negedge clk) if (rst_n) begin
    if (cycle % 2000 == 0) begin                    // change the traffic now and then
      latency = 1 + $urandom_range(63); if ($urandom_range(3) == 0) latency = 1 + $urandom_range(2);
      ready_pct = $urandom_range(3) == 0 ? 100 : 10 + $urandom_range(90);
      for (int p = 0; p < 3; p++) rate[p] = $urandom_range(3) == 0 ? 100 : $urandom_range(100);
    end
    for (int p = 0; p < 3; p++) if (!s_valid[p] || taken[p]) begin
      bit go;
      go = $urandom_range(99) < rate[p];
      if (p == 0 && mode == 0) begin
        if (burst == 0 && pause == 0) begin burst = 1 + $urandom_range(9); if ($urandom_range(1)) burst = 10; end
        if (pause != 0) go = 0;
      end
      if (total >= n) go = 0;
      s_valid[p] = go;
      if (go) begin
        s_write[p] = p != 0 || mode == 1 ? $urandom_range(2) == 0 : 1'b0;
        s_addr[p] = 22'($urandom_range(LINES-1));
        s_wdata[p] = random_line(); s_be[p] = $urandom;
      end
    end
    if (pause != 0) pause--;
    m_ready = $urandom_range(99) < ready_pct;
    m_rvalid = 0; m_rdata = random_line();
    if (due.size() != 0 && due[0] <= cycle) begin
      m_rvalid = 1; m_rdata = flying.pop_front(); void'(due.pop_front());
    end
  end

  always @(posedge clk) if (rst_n) begin
    int p, outstanding; bit [2:0] can; bit l2, blit; logic [255:0] owed;
    cycle++;
    outstanding = owners.size();
    seen[outstanding > 8 ? 8 : outstanding]++;
    for (int i = 0; i < 3; i++) can[i] = s_valid[i] && (s_write[i] || outstanding < 8);
    // L2 and BitBLT in turn: the one whose turn it is is not overtaken
    l2 = can[1] && !(had_l2 && s_valid[2]);
    blit = can[2] && !(!had_l2 && s_valid[1]);

    // answers, to their owner in the same clock
    if (m_rvalid) begin
      p = owners.pop_front();
      if (s_rvalid !== 3'b001 << p) $fatal(1, "answer to %b, owner %0d, cycle %0d", s_rvalid, p, cycle);
      owed = expected.pop_front();                  // not inside the comparison: popped once
      if (s_rdata !== owed) $fatal(1, "wrong data for port %0d, cycle %0d", p, cycle);
      answered[p]++;
    end else if (s_rvalid !== 0) $fatal(1, "answer from nowhere");

    // the request on its way
    if (held) begin
      if (!m_valid || m_write !== h_write || m_addr !== h_addr || (m_write && (m_wdata !== h_wdata || m_be !== h_be)))
        $fatal(1, "request changed while waiting, cycle %0d", cycle);
    end else begin
      if (m_valid !== (can[0] || l2 || blit)) $fatal(1, "m_valid %b with requests %b, cycle %0d", m_valid, can, cycle);
      want = can[0] ? 0 : l2 ? 1 : 2;
      if (can == 3'b010 || can == 3'b001 || can == 3'b100) alone++;
    end
    if (m_valid) begin                              // nothing is added to the chosen request
      if (m_write !== s_write[want] || m_addr !== s_addr[want] || (m_write && (m_wdata !== s_wdata[want] || m_be !== s_be[want])))
        $fatal(1, "not the request of port %0d, cycle %0d", want, cycle);
      if (s_ready !== (m_ready ? 3'b001 << want : 3'b000)) $fatal(1, "ready %b for port %0d, cycle %0d", s_ready, want, cycle);
      if (!m_write && outstanding >= 8) $fatal(1, "ninth read, cycle %0d", cycle);
    end else if (s_ready !== 0) $fatal(1, "ready without a request");
    held = m_valid && !m_ready;
    h_write = m_write; h_addr = m_addr; h_wdata = m_wdata; h_be = m_be;

    taken = s_valid & s_ready;
    if (m_valid && m_ready) begin
      p = want; total++; sent[p]++;
      // the controller takes the request from the memory port, the reference from the granted port
      if (m_write) memory[m_addr[10:5]] = merge(memory[m_addr[10:5]], m_wdata, m_be);
      else begin
        int t;
        t = cycle + latency; if (due.size() != 0 && due[$] >= t) t = due[$] + 1;
        flying.push_back(memory[m_addr[10:5]]); due.push_back(t);
      end
      if (s_write[p]) refmem[s_addr[p][10:5]] = merge(refmem[s_addr[p][10:5]], s_wdata[p], s_be[p]);
      else begin expected.push_back(refmem[s_addr[p][10:5]]); owners.push_back(p); end
      if (p != 0) had_l2 = p == 1;
      if (p == 0 && mode == 0) begin burst--; if (burst == 0) pause = 250 + $urandom_range(300); end
      for (int i = 1; i < 3; i++) if (i != p && s_valid[i]) others[i]++;
      if (p == 2 && s_valid[1]) blits++;
    end
    // L2 waits for at most one display line and one BitBLT request, BitBLT for at most one of L2
    if (blits > 1) $fatal(1, "L2 waits for two BitBLT requests, cycle %0d", cycle);
    if (mode == 0 && others[1] > 11) $fatal(1, "L2 waits for %0d requests, cycle %0d", others[1], cycle);
    for (int i = 1; i < 3; i++) begin
      if (others[i] > longest[i]) longest[i] = others[i];
      if (!s_valid[i] || taken[i]) others[i] = 0;
    end
    if (!s_valid[1] || taken[1]) blits = 0;

    if (total >= n && s_valid == 0 && owners.size() == 0) begin
      for (int i = 0; i < LINES; i++) if (memory[i] !== refmem[i]) $fatal(1, "memory differs at line %0d", i);
      for (int i = 1; i <= 8; i++) if (seen[i] == 0) $fatal(1, "%0d reads outstanding never happened", i);
      for (int i = 0; i < 3; i++) if (sent[i] < n/50) $fatal(1, "port %0d: %0d requests", i, sent[i]);
      if (alone < 100) $fatal(1, "lone requests %0d", alone);
      $display("PASS mem_share seed=%0d mode=%0d: %0d requests (%0d/%0d/%0d), %0d answers, 8 outstanding in %0d cycles, longest wait L2 %0d BitBLT %0d",
        seed, mode, total, sent[0], sent[1], sent[2], answered[0]+answered[1]+answered[2], seen[8], longest[1], longest[2]);
      $finish;
    end
    if (cycle > 100*n) $fatal(1, "stuck");
  end

  initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("mode=%d", mode)) mode = 0;
    if (!$value$plusargs("n=%d", n)) n = 100000;
    void'($urandom(seed));
    for (int i = 0; i < LINES; i++) begin memory[i] = random_line(); refmem[i] = memory[i]; end
    repeat (4) @(negedge clk);
    rst_n = 1;
  end
endmodule
