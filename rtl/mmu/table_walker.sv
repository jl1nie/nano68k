// Fixed 10/10/12 short-descriptor profile. See docs/m0/walker.md.
module table_walker (
  input logic clk, reset, start, wr, probe,   // probe: search only, change nothing
  input logic [31:0] va, root,
  output logic busy, done,
  output logic [2:0] status,
  output logic [19:0] ppn,
  output logic wp, modified, ci, second,
  output logic req, we,
  output logic [31:0] addr, wdata,
  input logic ack, err,
  input logic [31:0] rdata
);
  localparam logic [2:0] OK=0, INVALID=1, PROTECT=2, BUS_ERROR=3, UNSUPPORTED=4;
  typedef enum logic [1:0] {IDLE, READ_DESC, WRITE_DESC, FINISH} state_t;
  state_t state;
  logic leaf, write_access, keep;
  assign second = leaf;
  logic [19:0] vpn;
  logic [27:0] base;
  wire [9:0] idx = leaf ? vpn[9:0] : vpn[19:10];
  wire [31:0] updated = keep ? rdata : rdata | 32'h8 |
                        ((leaf && write_access) ? 32'h10 : 32'h0);

  assign addr = {base,4'b0} + {20'b0,idx,2'b0};
  assign req = state == READ_DESC || state == WRITE_DESC;
  assign we = state == WRITE_DESC;
  assign busy = state != IDLE;
  assign done = state == FINISH;

  always_ff @(posedge clk) begin
    if (reset) begin
      state <= IDLE;
      status <= OK;
    end else if (req && ack && err) begin
      status <= BUS_ERROR;
      state <= FINISH;
    end else case (state)
      IDLE: if (start) begin
        leaf <= 0;
        base <= root[31:4];
        vpn <= va[31:12];
        write_access <= wr && !probe;
        keep <= probe;
        wp <= 0;
        status <= OK;
        state <= READ_DESC;
      end
      READ_DESC: if (ack) begin
        if (rdata[1:0] == 0) begin
          status <= INVALID;
          state <= FINISH;
        end else if (rdata[1:0] != (leaf ? 2'd1 : 2'd2)) begin
          status <= UNSUPPORTED;
          state <= FINISH;
        end else if (leaf && write_access && (wp || rdata[2])) begin
          status <= PROTECT;
          state <= FINISH;
        end else begin
          wp <= wp | rdata[2];
          if (leaf) begin
            ppn <= updated[31:12];
            modified <= updated[4];
            ci <= updated[6];
          end
          if (updated != rdata) begin
            wdata <= updated;
            state <= WRITE_DESC;
          end else if (leaf) state <= FINISH;
          else begin
            base <= rdata[31:4];
            leaf <= 1;
          end
        end
      end
      WRITE_DESC: if (ack) begin
        if (leaf) state <= FINISH;
        else begin
          base <= wdata[31:4];
          leaf <= 1;
          state <= READ_DESC;
        end
      end
      default: state <= IDLE;
    endcase
  end
endmodule
