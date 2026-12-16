// =============================================================================
// isp_lbuf : simple dual-port line buffer (one write port, one registered read
// port), inferred as block RAM. The design never reads and writes the same
// address in the same cycle (see isp_debayer_core), so the read-during-write
// behaviour is not relied upon.
// =============================================================================
module isp_lbuf #(
    parameter AW = 10,
    parameter DW = 16
) (
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] wa,
    input  wire [DW-1:0] wd,
    input  wire [AW-1:0] ra,
    output reg  [DW-1:0] rq
);

  reg [DW-1:0] mem [0:(1<<AW)-1];

  always @(posedge clk) begin
    if (we) mem[wa] <= wd;
    rq <= mem[ra];
  end

endmodule
