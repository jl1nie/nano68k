// M0 single-beat CPU adapter. See docs/m0/cpu.md for restrictions.
module tg68_bridge (
  input logic clk, reset, ack, cmd, fault_ack, in_exception,
  input logic [1:0] ls, lanes,
  input logic [2:0] fc, cmd_op,
  input logic [31:0] va, tc, tt0, tt1,
  input logic [63:0] crp,
  input logic [15:0] wd, rd,
  output logic [31:0] pa,
  output logic [15:0] data,
  output logic [1:0] ps, strobes,
  output logic stall, failed, fault, double_halt
);
  typedef enum logic [2:0] {IDLE, TRANSLATE, ISSUE, HALT, FAULT_WAIT, DOUBLE_FAULT} state_t;
  state_t state;
  logic [63:0] root_q, cfg;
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
    else if (tt0!=tt0_q) begin sel=2; cfg={32'b0,tt0}; end
    else if (tt1!=tt1_q) begin sel=3; cfg={32'b0,tt1}; end
    else if (tc!=tc_q) begin sel=16; cfg={32'b0,tc}; end
  end
  logic pending, seen;
  wire invalidate = pending || (cmd && !seen && cmd_op==1);
  wire configure = state==IDLE && sel!=0;
  wire valid = state==IDLE && (!cmd || seen) && ls!=1;
  mmu030 mmu (
    .clk, .reset, .valid, .wr(ls==3), .va, .fc, .ready, .done,
    .ci(), .pa(translated), .status, .cfg_we(configure), .flush(invalidate),
    .sel, .wdata(cfg), .cfg_ready, .rdata(), .req, .we, .addr,
    .desc_out(desc), .ack(ack && low), .err(1'b0), .desc_in({upper,rd}));

  assign fault = state==FAULT_WAIT;
  assign failed = state==HALT;
  assign double_halt = state==DOUBLE_FAULT;
  // The access starts in the cycle that delivers its translation.
  wire issue = state==ISSUE || (state==TRANSLATE && done && status==0);
  wire [31:0] target = state==ISSUE ? physical : translated;
  assign stall = !reset && !issue &&
                 (state!=IDLE || configure || (cmd && cmd_op!=1) || ls!=1);
  assign ps = req ? (we ? 2'b11 : 2'b10) : issue ? ls_q : 2'b01;
  assign pa = req ? {addr[31:2],low,1'b0} : issue ? target : {20'b0,va[11:0]};  // idle: offset hint
  assign data = req ? (low ? desc[15:0] : desc[31:16]) : wd;
  assign strobes = req ? 2'b00 : issue ? lanes_q : 2'b11;

  // synthesis translate_off
  always @(posedge clk) if (!reset && issue && {ls,lanes}!=={ls_q,lanes_q})
    $fatal(1,"CPU changed an issued access: %b to %b",{ls_q,lanes_q},{ls,lanes});
  // synthesis translate_on

  always_ff @(posedge clk) begin
    if (reset) begin
      state<=IDLE; low<=0; seen<=0; pending<=0;
      root_q<=0; tc_q<=0; tt0_q<=0; tt1_q<=0;
    end else begin
      seen <= cmd;
      pending <= invalidate && !cfg_ready;
      if (req && ack) begin
        if (!low) upper<=rd;
        low<=!low;
      end
      case (state)
        IDLE: if (cmd && cmd_op!=1) state<=HALT;
          else if (configure && cfg_ready) begin
            case (sel)
              19: root_q<=crp;
              16: tc_q<=tc;
              2: tt0_q<=tt0;
              3: tt1_q<=tt1;
              default: ;
            endcase
          end else if (valid && ready) begin ls_q<=ls; lanes_q<=lanes; state<=TRANSLATE; end
        TRANSLATE: if (done) begin
          physical<=translated;
          if (status==0) state<=ack ? IDLE : ISSUE;
          else if (in_exception && (status==1 || status==2)) state<=DOUBLE_FAULT;
          else if ((status==1 || status==2) && ls!=1) state<=FAULT_WAIT;
          else state<=HALT;
        end
        ISSUE: if (ack) state<=IDLE;
        FAULT_WAIT: if (fault_ack) state<=IDLE;
        DOUBLE_FAULT: state<=DOUBLE_FAULT;
        default: state<=HALT;
      endcase
    end
  end
endmodule
