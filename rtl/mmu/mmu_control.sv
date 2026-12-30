module mmu_control (
  input logic clk, reset, accept, bypass, supported,
  input logic response, allow, violation, walk_done,
  input logic [2:0] walk_status,
  output logic idle, lookup, start, fill, done, direct,
  output logic [2:0] status
);
  typedef enum logic [2:0] {IDLE, ROUTE, CHECK, WALK, RETRY} state_t;
  state_t state;
  assign idle = state == IDLE;
  assign direct = state == ROUTE && bypass;
  assign lookup = (state == ROUTE && !bypass && supported) || state == RETRY;
  assign start = state == CHECK && response && !allow && !violation;
  assign fill = state == WALK && walk_done && walk_status == 0;

  always_comb begin
    done = 0;
    status = 0;
    case (state)
      ROUTE: begin
        done = bypass || !supported;
        if (!bypass && !supported) status = 4;
      end
      CHECK: begin
        done = response && (allow || violation);
        if (violation) status = 2;
      end
      WALK: if (walk_done && walk_status != 0) begin
        done = 1;
        status = walk_status;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (reset || done) state <= IDLE;
    else case (state)
      IDLE: if (accept) state <= ROUTE;
      ROUTE, RETRY: state <= CHECK;
      CHECK: if (start) state <= WALK;
      WALK: if (fill) state <= RETRY;
      default: state <= IDLE;
    endcase
  end
endmodule
