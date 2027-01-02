// Single-beat CPU adapter with MMU. Contract: docs/system/nano.md, first use docs/m0/cpu.md.
module tg68_bridge (
  input logic clk, reset, ack, berr, cmd, fault_ack, in_exception, rmw, cmd_areg,
  input logic [1:0] ls, lanes,
  input logic [2:0] fc, cmd_op, cmd_fc, cmd_level,
  input logic [31:0] va, tc, tt0, tt1,
  input logic [63:0] crp, srp,
  input logic [15:0] wd, rd,
  output logic [31:0] pa,
  output logic [15:0] data,
  output logic [1:0] ps, strobes,
  output logic stall, failed, fault, double_halt,
  output logic [15:0] mmusr,
  output logic mmusr_we
);
  typedef enum logic [2:0] {IDLE, TRANSLATE, ISSUE, HALT, FAULT_WAIT, DOUBLE_FAULT, TEST} state_t;
  state_t state;
  logic [63:0] root_q, super_q, cfg;
  logic [31:0] tc_q, tt0_q, tt1_q, physical;
  logic [4:0] sel;
  logic low;
  logic [15:0] upper;
  logic [1:0] ls_q, lanes_q;               // the accepted access; ls itself settles late
  wire ready, cfg_ready, done, req, we;
  wire [2:0] status;
  wire [31:0] translated, addr, desc;
  always_comb begin
    sel=0; cfg=0;
    if (crp!=root_q) begin sel=19; cfg=crp; end
    else if (srp!=super_q) begin sel=18; cfg=srp; end
    else if (tt0!=tt0_q) begin sel=2; cfg={32'b0,tt0}; end
    else if (tt1!=tt1_q) begin sel=3; cfg={32'b0,tt1}; end
    else if (tc!=tc_q) begin sel=16; cfg={32'b0,tc}; end
  end
  // A command is held while the CPU stalls; seen marks it as done.
  logic pending, seen;
  wire fresh = cmd && !seen;
  wire flush_all = cmd_op==1 || cmd_op==4, flush_page = cmd_op==6;
  wire test_ok = cmd_op==3 && cmd_level==7 && !cmd_areg;
  wire invalidate = pending || (fresh && flush_all);
  wire invalidate_page = fresh && flush_page;
  wire configure = state==IDLE && sel!=0;
  wire probe = state==IDLE && fresh && test_ok;
  wire valid = probe || (state==IDLE && !fresh && ls!=1);
  logic half_error;                        // an error on the first half of a descriptor
  mmu030 mmu (
    .clk, .reset, .valid, .wr(ls==3 && !probe), .rmw(rmw && !probe), .probe,
    .va, .fc(probe ? cmd_fc : fc), .mmusr, .ready, .done,
    .ci(), .pa(translated), .status, .cfg_we(configure), .flush(invalidate), .flush_slot(invalidate_page),
    .sel, .wdata(cfg), .cfg_ready, .rdata(), .req, .we, .addr,
    .desc_out(desc), .ack(ack && low), .err(berr || half_error), .desc_in({upper,rd}));

  assign fault = state==FAULT_WAIT;
  assign failed = state==HALT;
  assign double_halt = state==DOUBLE_FAULT;
  // The access starts in the cycle that delivers its translation.
  wire issue = state==ISSUE || (state==TRANSLATE && done && status==0);
  wire [31:0] target = state==ISSUE ? physical : translated;
  wire refused = issue && ack && berr;     // the CPU must not take this answer
  assign mmusr_we = state==TEST && done && status!=4;
  assign stall = !reset && (refused || (!issue &&
                 (state!=IDLE || configure || (fresh && !flush_all && !flush_page) || ls!=1)));
  assign ps = req ? (we ? 2'b11 : 2'b10) : issue ? ls_q : 2'b01;
  assign pa = req ? {addr[31:2],low,1'b0} : issue ? target : {20'b0,va[11:0]};  // idle: offset hint
  assign data = req ? (low ? desc[15:0] : desc[31:16]) : wd;
  assign strobes = req ? 2'b00 : issue ? lanes_q : 2'b11;

  // synthesis translate_off
  logic was_reset = 0;                     // before it, registers hold anything
  always @(posedge clk) if (reset) was_reset <= 1; else if (was_reset && issue && {ls,lanes}!=={ls_q,lanes_q})
    $fatal(1,"CPU changed an issued access: %b to %b",{ls_q,lanes_q},{ls,lanes});
  // synthesis translate_on

  always_ff @(posedge clk) begin
    if (reset) begin
      state<=IDLE; low<=0; seen<=0; pending<=0; half_error<=0;
      root_q<=0; super_q<=0; tc_q<=0; tt0_q<=0; tt1_q<=0;
    end else begin
      seen <= cmd && (seen || flush_all || flush_page || mmusr_we);
      pending <= (invalidate || invalidate_page) && !cfg_ready;
      if (req && ack) begin
        if (!low) upper<=rd;
        half_error<=!low && berr;
        low<=!low;
      end
      case (state)
        IDLE: if (fresh && !flush_all && !flush_page && !test_ok) state<=HALT;
          else if (configure && cfg_ready) begin
            case (sel)
              19: root_q<=crp;
              18: super_q<=srp;
              16: tc_q<=tc;
              2: tt0_q<=tt0;
              3: tt1_q<=tt1;
              default: ;
            endcase
          end else if (probe) begin if (ready) state<=TEST; end
          else if (valid && ready) begin ls_q<=ls; lanes_q<=lanes; state<=TRANSLATE; end
        TRANSLATE: if (done) begin
          physical<=translated;
          if (status==0) state<=!ack ? ISSUE : !berr ? IDLE : in_exception ? DOUBLE_FAULT : FAULT_WAIT;
          else if (in_exception && status!=4) state<=DOUBLE_FAULT;
          else if (status!=4 && ls!=1) state<=FAULT_WAIT;
          else state<=HALT;
        end
        ISSUE: if (ack) state<=!berr ? IDLE : in_exception ? DOUBLE_FAULT : FAULT_WAIT;
        TEST: if (done) state<=status==4 ? HALT : IDLE;
        FAULT_WAIT: if (fault_ack) state<=IDLE;
        DOUBLE_FAULT: state<=DOUBLE_FAULT;
        default: state<=HALT;
      endcase
    end
  end
endmodule
