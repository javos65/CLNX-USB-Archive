// =============================================================================
// isp_debayer_core : RAW (8 bit, 2 pixels per clock) to RGB888 (2 pixels per
// clock) bilinear demosaic with edge mirroring.
//
// Stream contract (identical to b2p_axis -> image_debayer -> axis_to_parallel):
//   input : tdata = {pix1[7:0], pix0[7:0]} (pix0 = even column), tuser =
//           {eof, lv, sof}. A cycle is a pixel pair when tvalid & tuser[1].
//           Cycles with tuser[1] = 0 (the dummy cycles of b2p_axis) are ignored.
//           The core never back-pressures (tready = 1), like the reference.
//   output: tdata = {B1,G1,R1,B0,G0,R0}, tuser = {eof, lv, sof} on pixel
//           pairs, plus one extra cycle per line with tvalid = 1, tuser = 0 and
//           tlast = 1 (axis_to_parallel ends its line-valid on tvalid & tlast).
//
// Method: two line buffers hold the previous two lines. When line n arrives the
// output line n-1 is produced (N = n-2, C = n-1, S = n). The first output line
// mirrors N to S; after the last input line (tuser[2]) a flush line is
// generated from the buffers with S mirrored to N. Columns are mirrored at both
// edges. Configuration is sampled at the start of each frame.
// =============================================================================
module isp_debayer_core #(
    parameter AW = 10                       // line buffer depth = 2**AW pairs
) (
    input  wire          clk,
    input  wire          rst_n,

    input  wire [1:0]    cfg_pattern,       // 0 RGGB, 1 GRBG, 2 GBRG, 3 BGGR
    input  wire          cfg_enable,        // 1 = demosaic, 0 = raw replicated to RGB

    input  wire          s_tvalid,
    input  wire [15:0]   s_tdata,
    input  wire          s_tlast,
    input  wire [2:0]    s_tuser,
    output wire          s_tready,

    output reg           m_tvalid,
    output reg  [47:0]   m_tdata,
    output reg           m_tlast,
    output reg  [2:0]    m_tuser,
    output wire [6:0]    m_tkeep,
    output wire [6:0]    m_tstrobe,

    output reg  [15:0]   frame_cnt,
    output reg  [AW:0]   width_pairs,
    output reg           err_overflow
);

  assign s_tready  = 1'b1;
  assign m_tkeep   = 7'h3F;
  assign m_tstrobe = 7'h3F;

  localparam [AW-1:0] K_MAX = {AW{1'b1}};

  // ---------------------------------------------------------------- stage 0
  wire in_act;
  reg            act0;
  reg  [15:0]    d0;
  reg            eof0;
  reg  [AW-1:0]  k0;
  reg  [15:0]    ln0;
  reg  [1:0]     pat_l;
  reg            en_l;

  reg            fl_arm, fl_run;
  reg  [2:0]     fl_dly;
  reg  [AW-1:0]  fk, kmax;
  reg            lastpar;
  reg            fbv;

  wire fl_busy = fl_arm | fl_run;

  assign in_act = s_tvalid & s_tuser[1] & ~fl_busy;

  wire [AW-1:0] k_next = act0 ? (k0 + 1'b1) : {AW{1'b0}};

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      act0 <= 1'b0; d0 <= 16'd0; eof0 <= 1'b0; k0 <= {AW{1'b0}};
      ln0 <= 16'd0; pat_l <= 2'd0; en_l <= 1'b1; err_overflow <= 1'b0;
    end else begin
      act0 <= in_act;
      if (in_act) begin
        d0   <= s_tdata;
        eof0 <= s_tuser[2];
        k0   <= k_next;
        if (!act0) begin
          ln0 <= s_tuser[0] ? 16'd0 : ln0 + 1'b1;
          if (s_tuser[0]) begin
            pat_l <= cfg_pattern;
            en_l  <= cfg_enable;
          end
        end
        if (act0 && (k0 == K_MAX)) err_overflow <= 1'b1;
      end
    end
  end

  // ------------------------------------------------------------ flush engine
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fl_arm <= 1'b0; fl_run <= 1'b0; fl_dly <= 3'd0; fk <= {AW{1'b0}};
      kmax <= {AW{1'b0}}; lastpar <= 1'b0; fbv <= 1'b0;
      width_pairs <= {(AW+1){1'b0}};
    end else begin
      fbv <= fl_run;
      if (act0 && eof0) begin
        fl_arm  <= 1'b1;
        kmax    <= k0;
        lastpar <= ln0[0];
        width_pairs <= {1'b0, k0} + 1'b1;
        fl_dly  <= 3'd4;
      end else if (fl_arm && !fl_run) begin
        if (!act0) begin
          if (fl_dly != 3'd0) fl_dly <= fl_dly - 1'b1;
          else begin fl_run <= 1'b1; fk <= {AW{1'b0}}; end
        end
      end else if (fl_run) begin
        if (fk == kmax) begin
          fl_run <= 1'b0;
          fl_arm <= 1'b0;
        end else begin
          fk <= fk + 1'b1;
        end
      end
    end
  end

  // ------------------------------------------------------------ line buffers
  wire [AW-1:0] ra = fl_run ? fk : k_next;
  wire [15:0]   a_q;   // L1[k]  : previous line
  wire [15:0]   b_q;   // L2[k]  : line before previous

  isp_lbuf #(.AW(AW), .DW(16)) u_l1 (
    .clk(clk), .we(act0), .wa(k0), .wd(d0),  .ra(ra), .rq(a_q));
  isp_lbuf #(.AW(AW), .DW(16)) u_l2 (
    .clk(clk), .we(act0), .wa(k0), .wd(a_q), .ra(ra), .rq(b_q));

  // ------------------------------------------------- stage 1 -> window inputs
  reg          si_v, si_fl, si_par, si_first;
  reg  [15:0]  si_n, si_c, si_s;

  wire real_beat  = act0 && (ln0 != 16'd0);
  wire first_line = (ln0 == 16'd1);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      si_v <= 1'b0; si_fl <= 1'b0; si_par <= 1'b0; si_first <= 1'b0;
      si_n <= 16'd0; si_c <= 16'd0; si_s <= 16'd0;
    end else begin
      si_v     <= real_beat | fbv;
      si_fl    <= fbv;
      si_first <= ~fbv & first_line;
      si_par   <= fbv ? lastpar : ~ln0[0];
      si_c     <= a_q;
      if (fbv) begin
        si_n <= b_q;
        si_s <= b_q;
      end else begin
        si_n <= first_line ? d0 : b_q;
        si_s <= d0;
      end
    end
  end

  // ------------------------------------------------------- stage 2: compute
  reg          si_v_d;
  reg          r1_valid, r1_first, r1_fl, r1_par, r1_frstline;
  reg  [15:0]  r0n, r0c, r0s, r1n, r1c, r1s;

  wire endtick = si_v_d & ~si_v;
  wire do_comp = (si_v & r1_valid) | endtick;

  // pixel 0 (even column) and pixel 1 (odd column) windows
  wire [7:0] wn = r1_first ? r1n[15:8] : r0n[15:8];
  wire [7:0] wc = r1_first ? r1c[15:8] : r0c[15:8];
  wire [7:0] ws = r1_first ? r1s[15:8] : r0s[15:8];
  wire [7:0] en_ = endtick ? r1n[7:0] : si_n[7:0];
  wire [7:0] ec  = endtick ? r1c[7:0] : si_c[7:0];
  wire [7:0] es  = endtick ? r1s[7:0] : si_s[7:0];

  wire [7:0] p0_r, p0_g, p0_b, p1_r, p1_g, p1_b;

  isp_demosaic_px #(.DW(8)) u_px0 (
    .nl(wn), .nc(r1n[7:0]), .nr(r1n[15:8]),
    .cl(wc), .cc(r1c[7:0]), .cr(r1c[15:8]),
    .sl(ws), .sc(r1s[7:0]), .sr(r1s[15:8]),
    .r_par(r1_par), .c_par(1'b0), .pattern(pat_l),
    .r_o(p0_r), .g_o(p0_g), .b_o(p0_b));

  isp_demosaic_px #(.DW(8)) u_px1 (
    .nl(r1n[7:0]), .nc(r1n[15:8]), .nr(en_),
    .cl(r1c[7:0]), .cc(r1c[15:8]), .cr(ec),
    .sl(r1s[7:0]), .sc(r1s[15:8]), .sr(es),
    .r_par(r1_par), .c_par(1'b1), .pattern(pat_l),
    .r_o(p1_r), .g_o(p1_g), .b_o(p1_b));

  wire [47:0] rgb_dem = {p1_b, p1_g, p1_r, p0_b, p0_g, p0_r};
  wire [47:0] rgb_raw = {r1c[15:8], r1c[15:8], r1c[15:8], r1c[7:0], r1c[7:0], r1c[7:0]};

  reg endtick_d;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      si_v_d <= 1'b0; r1_valid <= 1'b0; r1_first <= 1'b0; r1_fl <= 1'b0;
      r1_par <= 1'b0; r1_frstline <= 1'b0; endtick_d <= 1'b0;
      r0n <= 16'd0; r0c <= 16'd0; r0s <= 16'd0;
      r1n <= 16'd0; r1c <= 16'd0; r1s <= 16'd0;
      m_tvalid <= 1'b0; m_tdata <= 48'd0; m_tlast <= 1'b0; m_tuser <= 3'd0;
      frame_cnt <= 16'd0;
    end else begin
      si_v_d    <= si_v;
      endtick_d <= endtick;

      // window shift on every incoming beat
      if (si_v) begin
        r0n <= r1n; r0c <= r1c; r0s <= r1s;
        r1n <= si_n; r1c <= si_c; r1s <= si_s;
        r1_first    <= ~r1_valid;
        r1_valid    <= 1'b1;
        r1_fl       <= si_fl;
        r1_par      <= si_par;
        r1_frstline <= si_first;
      end else if (endtick) begin
        r1_valid <= 1'b0;
      end

      // output register
      m_tvalid <= 1'b0;
      m_tlast  <= 1'b0;
      m_tuser  <= 3'd0;
      if (do_comp) begin
        m_tvalid <= 1'b1;
        m_tdata  <= en_l ? rgb_dem : rgb_raw;
        m_tuser  <= { (endtick & r1_fl),
                      1'b1,
                      (r1_first & r1_frstline) };
      end else if (endtick_d) begin
        m_tvalid <= 1'b1;
        m_tlast  <= 1'b1;
        m_tdata  <= 48'd0;
      end

      if (do_comp && endtick && r1_fl) frame_cnt <= frame_cnt + 1'b1;
    end
  end

endmodule
