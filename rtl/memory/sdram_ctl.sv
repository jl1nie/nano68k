// SDR SDRAM controller and two-port arbiter. Contract: docs/memory/sdram.md
module sdram_ctl #(parameter int CLK_KHZ = 64800) (
  input logic clk, reset, output logic ready,
  input logic c_req, c_we, input logic [20:0] c_addr, input logic [3:0] c_be, input logic [31:0] c_wdata,
  output logic c_gnt, c_rvalid, output logic [31:0] c_rdata,
  input logic v_req, input logic [20:0] v_addr, input logic [3:0] v_len,
  input logic [5:0] v_step,                // words between the words of a video burst
  output logic v_gnt, v_rvalid, output logic [31:0] v_rdata,
  output logic cke, cs_n, ras_n, cas_n, we_n,
  // One register per pin, kept separate so each can sit in its I/O block.
  (* syn_preserve = 1 *) output logic [3:0] dqm,
  output logic [1:0] ba, output logic [10:0] a,
  input logic [31:0] dq_i, (* syn_preserve = 1 *) output logic [31:0] dq_o,
  (* syn_preserve = 1 *) output logic [31:0] dq_oe
);
  // Clocks needed to cover a time in nanoseconds.
  function automatic int cycles(input int ns);
    cycles = (ns * (CLK_KHZ / 100) + 9999) / 10000;
  endfunction
  localparam int RCD = cycles(20) < 2 ? 2 : cycles(20), RP = cycles(20), RAS = cycles(45), RC = cycles(65), RFC = cycles(75);
  localparam int WR = cycles(15) < 2 ? 2 : cycles(15);
  localparam int BOOT = 201 * (CLK_KHZ / 100) / 10 + 1;      // 201 us
  localparam int REFRESH = 15 * (CLK_KHZ / 100) / 10;        // 15 us, leaving 0.6 us to be served

  // {ras_n, cas_n, we_n}
  localparam logic [2:0] NOP = 3'b111, ACT = 3'b011, READ = 3'b101, WRITE = 3'b100,
                         PRE = 3'b010, REF = 3'b001, MRS = 3'b000;
  typedef enum logic [2:0] {S_BOOT, S_INIT, S_IDLE, S_COL, S_PRE, S_ACT} state_t;
  state_t state;

  // Down counters. An action is legal once its counters reach zero; loading
  // N-1 allows it N clocks after the command that loaded them.
  logic [14:0] boot;
  logic [3:0] tm, t_ras, t_rc, step;
  logic [10:0] refresh_cnt;
  logic refresh_due, turn_video;

  logic [20:0] at, nxt;                    // this column command's address and the next one's
  logic [5:0] inc;
  logic [3:0] left, req_be;
  logic [31:0] req_data;
  logic req_we, req_video;
  logic [2:0] rd, rd_video;                // reads in flight and their port
  wire column = state == S_COL && tm == 0;
  // inc is below a row of 256 words, so a change of bit 8 means the next word is in another row or bank.
  wire new_row = at[8] != nxt[8];

  wire open = state == S_IDLE && tm == 0 && t_rc == 0 && !refresh_due;
  wire pick_video = v_req && (!c_req || turn_video);
  assign v_gnt = open && pick_video;
  assign c_gnt = open && c_req && !pick_video;
  assign v_rdata = c_rdata;               // one input register, inside the I/O block
  assign cke = 1'b1;
  assign cs_n = 1'b0;

  always_ff @(posedge clk) begin
    {ras_n, cas_n, we_n} <= NOP;
    dq_oe <= '0;
    dqm <= ready ? 4'h0 : 4'hf;
    if (tm != 0) tm <= tm - 4'd1;
    if (t_ras != 0) t_ras <= t_ras - 4'd1;
    if (t_rc != 0) t_rc <= t_rc - 4'd1;
    rd <= {rd[1:0], 1'b0};
    rd_video <= {rd_video[1:0], req_video};
    c_rvalid <= rd[2] && !rd_video[2];
    v_rvalid <= rd[2] && rd_video[2];
    c_rdata <= dq_i;                       // three clocks after the READ command
    // Registered ahead of use; tRCD is at least two clocks, so it is ready for the first column command.
    nxt <= (column ? nxt : at) + 21'(inc);
    if (refresh_cnt == 0) begin refresh_cnt <= 11'(REFRESH - 1); refresh_due <= 1; end
    else refresh_cnt <= refresh_cnt - 11'd1;

    case (state)
      S_BOOT: if (boot == 0) state <= S_INIT; else boot <= boot - 15'd1;
      // Precharge all, eight refreshes, mode register: CAS 2, burst length 1.
      S_INIT: if (tm == 0) begin
        step <= step + 4'd1;
        if (step == 0) begin {ras_n, cas_n, we_n} <= PRE; a <= 11'h400; tm <= 4'(RP - 1); end
        else if (step <= 8) begin {ras_n, cas_n, we_n} <= REF; tm <= 4'(RFC - 1); end
        else begin
          {ras_n, cas_n, we_n} <= MRS; a <= 11'h020; ba <= 0; tm <= 4'd2;
          refresh_cnt <= 11'(REFRESH - 1); refresh_due <= 0;
          state <= S_IDLE; ready <= 1;
        end
      end
      S_IDLE: if (tm == 0 && t_rc == 0) begin
        if (refresh_due) begin
          {ras_n, cas_n, we_n} <= REF; tm <= 4'(RFC - 1); refresh_due <= 0;
        end else if (v_req || c_req) begin
          turn_video <= !pick_video;
          req_video <= pick_video;
          req_we <= !pick_video && c_we;
          req_be <= c_be; req_data <= c_wdata;
          left <= pick_video ? v_len : 4'd1;
          at <= pick_video ? v_addr : c_addr;
          inc <= pick_video ? v_step : 6'd1;
          {a, ba} <= pick_video ? v_addr[20:8] : c_addr[20:8];
          {ras_n, cas_n, we_n} <= ACT;
          tm <= 4'(RCD - 1); t_ras <= 4'(RAS - 1); t_rc <= 4'(RC - 1);
          state <= S_COL;
        end
      end
      S_COL: if (tm == 0) begin
        {ras_n, cas_n, we_n} <= req_we ? WRITE : READ;
        a <= {3'b000, at[7:0]};
        if (req_we) begin dq_oe <= '1; dqm <= ~req_be; tm <= 4'(WR - 1); end
        rd[0] <= !req_we; rd_video[0] <= req_video;
        dq_o <= req_data;
        at <= nxt;
        left <= left - 4'd1;
        if (left == 4'd1) state <= S_PRE;
        if (new_row) state <= S_PRE;
      end
      S_PRE: if (tm == 0 && t_ras == 0) begin
        {ras_n, cas_n, we_n} <= PRE; a <= 11'h400;
        tm <= 4'(RP - 1);
        state <= left == 0 ? S_IDLE : S_ACT;
      end
      // A burst continues in the next row.
      S_ACT: if (tm == 0 && t_rc == 0) begin
        {ras_n, cas_n, we_n} <= ACT; {a, ba} <= at[20:8];
        tm <= 4'(RCD - 1); t_ras <= 4'(RAS - 1); t_rc <= 4'(RC - 1);
        state <= S_COL;
      end
      default: state <= S_BOOT;
    endcase

    if (reset) begin
      state <= S_BOOT; boot <= 15'(BOOT); ready <= 0; step <= 0; tm <= 0; t_ras <= 0; t_rc <= 0;
      refresh_cnt <= 0; refresh_due <= 0; turn_video <= 0; rd <= 0; c_rvalid <= 0; v_rvalid <= 0;
      {ras_n, cas_n, we_n} <= NOP; dq_oe <= '0; dqm <= 4'hf; a <= 0; ba <= 0;
    end
  end
endmodule
