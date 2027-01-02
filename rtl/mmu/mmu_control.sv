module mmu_control (
  input logic clk, reset, accept, bypass, supported, probe,
  input logic response, allow, violation, walk_done,
  input logic [2:0] walk_status,
  output logic idle, lookup, start, fill, done, direct,
  output logic [2:0] status
);
  typedef enum logic [1:0] {IDLE, CHECK, WALK, RETRY} state_t;
  state_t state;
  assign idle = state == IDLE;
  // The translation cache is read while the request is accepted. In CHECK its
  // answer is used unless the access bypasses translation or cannot be translated.
  wire translate = !bypass && supported;
  assign direct = state == CHECK && bypass;
  assign lookup = (accept && !reset) || state == RETRY;
  assign start = state == CHECK && translate && (probe || (response && !allow && !violation));
  assign fill = state == WALK && walk_done && walk_status == 0 && !probe;

  always_comb begin
    done = 0;
    status = 0;
    case (state)
      CHECK: if (!translate) begin
        done = 1;
        if (!bypass) status = 4;
      end else if (!probe) begin
        done = response && (allow || violation);
        if (violation) status = 2;
      end
      WALK: if (walk_done && !fill) begin
        done = 1;
        status = walk_status;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (reset || done) state <= IDLE;
    else case (state)
      IDLE: if (accept) state <= CHECK;
      RETRY: state <= CHECK;
      CHECK: if (start) state <= WALK;
      WALK: if (fill) state <= RETRY;
      default: state <= IDLE;
    endcase
  end
endmodule
