// =============================================================================
// isp_demosaic_px : bilinear demosaic of one output pixel from a 3x3 window.
// Purely combinational. Output colour order is {B,G,R} (R in bits [7:0]),
// which is the order used by the existing axis_to_parallel / CSC chain.
//
//   r_par   : row parity of the centre pixel (0 = even row)
//   c_par   : column parity of the centre pixel (0 = even column)
//   pattern : position of the red sample, {row parity, column parity}
//             0 = RGGB, 1 = GRBG, 2 = GBRG, 3 = BGGR
// =============================================================================
module isp_demosaic_px #(
    parameter DW = 8
) (
    input  wire [DW-1:0] nl, nc, nr,
    input  wire [DW-1:0] cl, cc, cr,
    input  wire [DW-1:0] sl, sc, sr,
    input  wire          r_par,
    input  wire          c_par,
    input  wire [1:0]    pattern,
    output reg  [DW-1:0] r_o,
    output reg  [DW-1:0] g_o,
    output reg  [DW-1:0] b_o
);

  wire rr = pattern[1];
  wire rc = pattern[0];

  wire site_r  = (r_par == rr) && (c_par == rc);   // red sample
  wire site_b  = (r_par != rr) && (c_par != rc);   // blue sample
  wire site_gr = (r_par == rr) && (c_par != rc);   // green on a red row
  // remaining case: green on a blue row

  wire [DW+1:0] xsum = nc + sc + cl + cr;
  wire [DW+1:0] diag  = nl + nr + sl + sr;
  wire [DW:0]   hsum  = cl + cr;
  wire [DW:0]   vsum  = nc + sc;

  wire [DW-1:0] xsum_avg = (xsum + 2'd2) >> 2;
  wire [DW-1:0] diag_avg  = (diag  + 2'd2) >> 2;
  wire [DW-1:0] h_avg     = (hsum  + 1'b1) >> 1;
  wire [DW-1:0] v_avg     = (vsum  + 1'b1) >> 1;

  always @* begin
    if (site_r) begin
      r_o = cc;        g_o = xsum_avg; b_o = diag_avg;
    end else if (site_b) begin
      r_o = diag_avg;  g_o = xsum_avg; b_o = cc;
    end else if (site_gr) begin
      r_o = h_avg;     g_o = cc;        b_o = v_avg;
    end else begin
      r_o = v_avg;     g_o = cc;        b_o = h_avg;
    end
  end

endmodule
