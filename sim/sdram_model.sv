// Checking model of the assumed 2Mx32 SDR SDRAM. See docs/memory/sdram.md.
`timescale 1ns/1ps
module sdram_model(
  input logic clk, cke, cs_n, ras_n, cas_n, we_n, input logic [3:0] dqm,
  input logic [1:0] ba, input logic [10:0] a, inout wire [31:0] dq
);
  logic [31:0] mem [0:2097151];
  logic open [0:3]; logic [10:0] row [0:3];
  realtime t_act [0:3], t_pre [0:3], t_wr [0:3], t_ref, t_mrs, t_on, t_any_act;
  int clk_wr [0:3], clk_mrs, clocks, refreshes, max_gap_ns;
  bit configured, precharged, watching;
  logic [31:0] q1; logic r, v1, v2, driving; logic [31:0] out;
  assign dq = driving ? out : 32'bz;
  wire [2:0] cmd = {ras_n, cas_n, we_n};
  task automatic need(input realtime since, input real ns, input string what);
    if ($realtime - since < ns - 0.01) $fatal(1, "%s: %0.1f ns", what, $realtime - since);
  endtask
  task power_up;
    configured=0; precharged=0; watching=0; refreshes=0; t_on=$realtime; clocks=0;
    v1=0; v2=0; driving=0; t_ref=-1000; t_mrs=-1000; t_any_act=-1000; clk_mrs=-10;
    for (int i=0;i<4;i++) begin open[i]=0; t_act[i]=-1000; t_pre[i]=-1000; t_wr[i]=-1000; clk_wr[i]=-10; end
  endtask
  initial begin max_gap_ns=0; power_up; end
  always @(posedge clk) begin
    r = 0;
    clocks++;
    if (cke !== 1) $fatal(1, "CKE");
    if (^{cs_n, ras_n, cas_n, we_n} === 1'bx) begin if (clocks>4) $fatal(1, "unknown command"); end
    else if (!cs_n && cmd != 3'b111) begin
      if (!configured && $realtime - t_on < 200000) $fatal(1, "command before 200 us");
      need(t_ref, 75, "tRFC");
      if (clocks - clk_mrs < 2) $fatal(1, "tMRD");
      case (cmd)
        3'b011: begin // activate
          if (!configured) $fatal(1, "activate before configuration");
          if (open[ba]) $fatal(1, "bank already open");
          need(t_pre[ba], 20, "tRP"); need(t_act[ba], 65, "tRC"); need(t_any_act, 15, "tRRD");
          open[ba]=1; row[ba]=a; t_act[ba]=$realtime; t_any_act=$realtime;
        end
        3'b101, 3'b100: begin
          if (!open[ba]) $fatal(1, "column command to a closed bank");
          if (a[10]) $fatal(1, "auto-precharge is not expected");
          need(t_act[ba], 20, "tRCD");
          if (cmd == 3'b101) begin r=1; q1 <= mem[{row[ba], ba, a[7:0]}]; if (dqm !== 0) $fatal(1, "read mask"); end
          else begin
            if (^dqm === 1'bx || (^dq === 1'bx)) $fatal(1, "unknown write data");
            if (driving || v1 || v2) $fatal(1, "write overlaps read data");
            for (int i=0;i<4;i++) if (!dqm[i]) mem[{row[ba], ba, a[7:0]}][8*i +: 8] = dq[8*i +: 8];
            t_wr[ba]=$realtime; clk_wr[ba]=clocks;
          end
        end
        3'b010: begin // precharge
          for (int i=0;i<4;i++) if ((a[10] || ba==i) && open[i]) begin
            need(t_act[i], 45, "tRAS"); need(t_wr[i], 15, "tWR");
            if (clocks - clk_wr[i] < 2) $fatal(1, "tWR clocks");
            open[i]=0; t_pre[i]=$realtime;
          end
          if (a[10]) precharged=1;
          if (!configured) for (int i=0;i<4;i++) t_pre[i]=$realtime;
        end
        3'b001: begin // refresh
          if (!precharged) $fatal(1, "refresh before precharge");
          for (int i=0;i<4;i++) begin if (open[i]) $fatal(1, "refresh with an open bank"); need(t_pre[i], 20, "tRP"); end
          if (watching) begin
            if ($realtime - t_ref > 15625) $fatal(1, "refresh gap %0.0f ns", $realtime - t_ref);
            if ($realtime - t_ref > max_gap_ns) max_gap_ns = $realtime - t_ref;
          end
          t_ref=$realtime; refreshes++; watching = configured;
        end
        3'b000: begin // mode register: CAS 2, burst length 1
          if (refreshes < 8) $fatal(1, "%0d refreshes before mode set", refreshes);
          if (ba !== 0 || a[9:0] !== 10'h020) $fatal(1, "mode %h", a);
          for (int i=0;i<4;i++) need(t_pre[i], 20, "tRP");
          configured=1; watching=1; clk_mrs=clocks;
        end
        default: $fatal(1, "unexpected command %b", cmd);
      endcase
    end
    if (watching && $realtime - t_ref > 15625) $fatal(1, "refresh overdue");
    v1 <= r; v2 <= v1;
    // CAS 2: valid tAC after the next edge until tOH after the one that follows.
    if (v1) begin driving <= 1; out <= #6 q1; end
    else begin driving <= #2 0; end
    if (driving) out <= #2 32'bx;
  end
endmodule
