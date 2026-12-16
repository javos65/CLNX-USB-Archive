// =============================================================================
// isp_rawfe_apb : RAW10 front end of the ISP, AXI4-Stream in/out, 2 pixels per
//                 clock, APB3 slave. Works on the Bayer data before the demosaic.
//
//   1. Black level correction : v = max(raw10 - BLACK, 0)
//   2. Statistics (AE / AWB)  : per frame sum of R, G and B over all active
//                               pixels, after black level, before the gains
//   3. Gains                  : out = v * DGAIN * WB_c   per Bayer colour c
//                               (white balance and global digital gain)
//   4. Output                 : rounded and clipped to RAW8 for the demosaic
//
// Auto white balance (grey world): at the end of a frame a sequential divider
// computes  WB_R = (sumG/2)/sumR,  WB_B = (sumG/2)/sumB  (a Bayer frame holds two
// G samples per R and per B), clamped to [GAIN_MIN, GAIN_MAX]; WB_G = 1.0.
// New gains apply from the next start of frame. AUTO = 0 uses WB_R/G/B registers.
//
// Stream format (same as the debayer input):
//   s_axis_tdata [19:0] = {pixel1[9:0], pixel0[9:0]}, pixel0 = even column
//   s_axis_tuser[0] start of frame, [1] active pixel pair, [2] last pair of frame
//   s_axis_tlast        end of line (a beat without active pixels)
//   m_axis_tdata [15:0] = {pixel1[7:0], pixel0[7:0]}
// Fixed latency of 4 clocks, sideband delayed with the data, tready always 1.
//
// Register map (byte offsets)
//   0x00 VERSION RO 0x0004_0000
//   0x04 CTRL    RW [0] ENABLE (0 = bypass: raw10 >> 2), [1] AWB AUTO;  reset 3
//   0x08 PATTERN RW [1:0] red sample position {row,col}: 0 RGGB 1 GRBG 2 GBRG 3 BGGR
//   0x0C BLACK   RW [9:0] black level (RAW10 codes),  reset 64
//   0x10 DGAIN   RW [11:0] digital gain Q4.8,  256 = 1.0, reset 256
//   0x14 WB_R    RW [11:0] manual white balance gain Q2.10, 1024 = 1.0
//   0x18 WB_G    RW
//   0x1C WB_B    RW
//   0x20 STATUS  RO [15:0] frames with complete statistics
//   0x24 SUM_R   RO sum of R (RAW10, after black level) of the last frame
//   0x28 SUM_G   RO
//   0x2C SUM_B   RO
//   0x30 PIXCNT  RO active pixels of the last frame
//   0x34 CUR_R   RO white balance gain applied to the last frame, R
//   0x38 CUR_G   RO
//   0x3C CUR_B   RO
// Statistics are copied to the APB clock once per frame, PCLK and pix_clk may be
// asynchronous. Zero wait states, PSLVERR = 0.
// =============================================================================
module isp_rawfe_apb #(
    parameter [1:0]  DEFAULT_PATTERN = 2'd2,     // GBRG: IMX219 with 0x0172 = 0x02 (V flip)
    parameter [9:0]  DEFAULT_BLACK   = 10'd64,   // IMX219 black level in RAW10
    parameter [11:0] GAIN_MIN        = 12'd256,  // 0.25
    parameter [11:0] GAIN_MAX        = 12'd4095  // 3.999
) (
    input  wire        PCLK,
    input  wire        PRESETn,
    input  wire        PSEL,
    input  wire        PENABLE,
    input  wire        PWRITE,
    input  wire [7:0]  PADDR,
    input  wire [31:0] PWDATA,
    output reg  [31:0] PRDATA,
    output wire        PREADY,
    output wire        PSLVERR,

    input  wire        pix_clk,
    input  wire        pix_rst_n,

    input  wire        s_axis_tvalid,
    input  wire [19:0] s_axis_tdata,
    input  wire        s_axis_tlast,
    input  wire [2:0]  s_axis_tuser,
    output wire        s_axis_tready,

    output wire        m_axis_tvalid,
    output wire [15:0] m_axis_tdata,
    output wire        m_axis_tlast,
    output wire [2:0]  m_axis_tuser
);

  localparam [31:0] VERSION = 32'h0004_0000;
  localparam [11:0] ONE  = 12'd1024;
  localparam [11:0] DONE = 12'd256;               // digital gain 1.0

  assign PREADY        = 1'b1;
  assign PSLVERR       = 1'b0;
  assign s_axis_tready = 1'b1;

  // ------------------------------------------------------------ APB registers
  // cfg vector: [0] en, [1] auto, [3:2] pattern, [13:4] black, [25:14] dgain,
  //             [37:26] wb_r, [49:38] wb_g, [61:50] wb_b
  localparam [61:0] CFG_RST = {ONE, ONE, ONE, DONE, DEFAULT_BLACK, DEFAULT_PATTERN, 1'b1, 1'b1};
  reg  [61:0] r_cfg;
  wire apb_wr = PSEL & PENABLE & PWRITE;
  wire apb_rd = PSEL & ~PWRITE;
  wire [5:0] widx = PADDR[7:2];

  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) r_cfg <= CFG_RST;
    else if (apb_wr) begin
      case (widx)
        6'd1: r_cfg[1:0]   <= PWDATA[1:0];
        6'd2: r_cfg[3:2]   <= PWDATA[1:0];
        6'd3: r_cfg[13:4]  <= PWDATA[9:0];
        6'd4: r_cfg[25:14] <= PWDATA[11:0];
        6'd5: r_cfg[37:26] <= PWDATA[11:0];
        6'd6: r_cfg[49:38] <= PWDATA[11:0];
        6'd7: r_cfg[61:50] <= PWDATA[11:0];
        default: ;
      endcase
    end
  end

  // ------------------------------------------------ config -> pixel domain
  reg [61:0] c_s1, c_s2, c_prev, c_ok;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      c_s1 <= CFG_RST; c_s2 <= CFG_RST; c_prev <= CFG_RST; c_ok <= CFG_RST;
    end else begin
      c_s1 <= r_cfg; c_s2 <= c_s1; c_prev <= c_s2;
      if (c_s2 == c_prev) c_ok <= c_s2;
    end
  end

  // ------------------------------------------------------ frame / line state
  wire sof = s_axis_tvalid & s_axis_tuser[0];
  wire act = s_axis_tvalid & s_axis_tuser[1];
  wire eof = act & s_axis_tuser[2];

  // Settings latched at start of frame so a frame is processed consistently.
  reg        f_en;
  reg [1:0]  f_pat;
  reg [9:0]  f_blk;
  reg [15:0] f_cg [0:2];                           // combined gain per colour, Q6.10
  reg        row;                                  // row parity of the current line
  reg        act_d;                                // active pixel pair on the previous beat

  wire [1:0]  pat_n = sof ? c_ok[3:2] : f_pat;
  wire        row_n = sof ? 1'b0 : row;
  // colour of a sample: 0 R, 1 G, 2 B
  function [1:0] colour(input r, input c, input [1:0] p);
    begin
      if (r == p[1] && c == p[0])      colour = 2'd0;
      else if (r != p[1] && c != p[0]) colour = 2'd2;
      else                             colour = 2'd1;
    end
  endfunction
  wire [1:0] col0 = colour(row_n, 1'b0, pat_n);
  wire [1:0] col1 = colour(row_n, 1'b1, pat_n);

  // ------------------------------------------------------------- stage 1: BLC
  wire [9:0]  blk_n = sof ? c_ok[13:4] : f_blk;
  wire [9:0]  in0 = s_axis_tdata[9:0];
  wire [9:0]  in1 = s_axis_tdata[19:10];
  wire [9:0]  b0  = (in0 > blk_n) ? in0 - blk_n : 10'd0;
  wire [9:0]  b1  = (in1 > blk_n) ? in1 - blk_n : 10'd0;

  // ------------------------------------------------------------- statistics
  reg [31:0] acc [0:2];
  reg [31:0] acc_n;
  reg [31:0] nxt [0:2];
  reg [31:0] nxt_n;
  integer k;
  always @* begin
    for (k = 0; k < 3; k = k + 1) begin
      nxt[k] = sof ? 32'd0 : acc[k];
      if (act && col0 == k[1:0]) nxt[k] = nxt[k] + b0;
      if (act && col1 == k[1:0]) nxt[k] = nxt[k] + b1;
    end
    nxt_n = (sof ? 32'd0 : acc_n) + (act ? 32'd2 : 32'd0);
  end
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin acc[0] <= 0; acc[1] <= 0; acc[2] <= 0; acc_n <= 0; end
    else begin acc[0] <= nxt[0]; acc[1] <= nxt[1]; acc[2] <= nxt[2]; acc_n <= nxt_n; end
  end

  // ------------------------------------------------- AWB divider (grey world)
  reg [31:0] sum_r, sum_g, sum_b, pix_n;
  reg [11:0] auto_r, auto_b, res_r;
  reg [15:0] frames;
  reg        tog;

  localparam IDLE = 2'd0, DIV = 2'd1, FIN = 2'd2;
  reg [1:0]  st;
  reg        job;                                  // 0 = R, 1 = B
  reg [5:0]  cnt;
  reg [40:0] num;
  reg [31:0] den;
  reg [41:0] rem;
  reg [40:0] quo;
  localparam [5:0] NBITS = 6'd41;

  wire [41:0] rem_sh = {rem[40:0], num[40]};
  wire        ge     = (rem_sh >= {10'd0, den});
  wire [41:0] rem_nx = ge ? rem_sh - {10'd0, den} : rem_sh;
  wire [40:0] quo_nx = {quo[39:0], ge};

  function [11:0] clampq(input [40:0] q);
    begin
      if (q > {29'd0, GAIN_MAX})      clampq = GAIN_MAX;
      else if (q < {29'd0, GAIN_MIN}) clampq = GAIN_MIN;
      else                            clampq = q[11:0];
    end
  endfunction

  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      st <= IDLE; job <= 1'b0; cnt <= 6'd0; num <= 41'd0; den <= 32'd0; rem <= 42'd0;
      quo <= 41'd0; res_r <= ONE; sum_r <= 0; sum_g <= 0; sum_b <= 0; pix_n <= 0;
      auto_r <= ONE; auto_b <= ONE; frames <= 16'd0; tog <= 1'b0;
    end else begin
      case (st)
        IDLE: if (eof) begin
          sum_r <= nxt[0]; sum_g <= nxt[1]; sum_b <= nxt[2]; pix_n <= nxt_n;
          st <= DIV; job <= 1'b0; cnt <= 6'd0; rem <= 42'd0; quo <= 41'd0;
          den <= nxt[0];
          num <= {nxt[1], 9'd0};                   // (sumG / 2) << 10
        end
        DIV: begin
          if (den == 32'd0) begin
            quo <= {29'd0, ONE}; cnt <= NBITS;      // no data: unity gain
          end else begin
            rem <= rem_nx; quo <= quo_nx; num <= {num[39:0], 1'b0}; cnt <= cnt + 6'd1;
          end
          if (cnt == NBITS - 6'd1 || den == 32'd0) st <= FIN;
        end
        FIN: begin
          if (!job) begin
            res_r <= clampq(quo);
            job <= 1'b1; cnt <= 6'd0; rem <= 42'd0; quo <= 41'd0;
            den <= sum_b; num <= {sum_g, 9'd0}; st <= DIV;
          end else begin
            auto_r <= res_r; auto_b <= clampq(quo);
            frames <= frames + 16'd1; tog <= ~tog; st <= IDLE;
          end
        end
        default: st <= IDLE;
      endcase
    end
  end

  // ------------------------------------------- gains latched per frame
  wire [11:0] wb_r = c_ok[1] ? auto_r : c_ok[37:26];
  wire [11:0] wb_g = c_ok[1] ? ONE    : c_ok[49:38];
  wire [11:0] wb_b = c_ok[1] ? auto_b : c_ok[61:50];
  wire [23:0] cg_r = wb_r * c_ok[25:14];           // Q2.10 * Q4.8 = Q6.18
  wire [23:0] cg_g = wb_g * c_ok[25:14];
  wire [23:0] cg_b = wb_b * c_ok[25:14];
  reg  [11:0] cur_r, cur_g, cur_b, f_wr, f_wg, f_wb;

  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      f_en <= 1'b1; f_pat <= DEFAULT_PATTERN; f_blk <= DEFAULT_BLACK; row <= 1'b0; act_d <= 1'b0;
      f_cg[0] <= 16'd1024; f_cg[1] <= 16'd1024; f_cg[2] <= 16'd1024;
      f_wr <= ONE; f_wg <= ONE; f_wb <= ONE;
      cur_r <= ONE; cur_g <= ONE; cur_b <= ONE;
    end else begin
      if (sof) begin
        f_en <= c_ok[0]; f_pat <= c_ok[3:2]; f_blk <= c_ok[13:4];
        f_cg[0] <= cg_r[23:8]; f_cg[1] <= cg_g[23:8]; f_cg[2] <= cg_b[23:8];   // Q6.10
        f_wr <= wb_r; f_wg <= wb_g; f_wb <= wb_b;
        row <= 1'b0;
      end
      // A line ends when its run of active pixel pairs ends (same rule as the debayer, which
      // counts lines from the active runs). tlast is not used: the upstream b2p stream does not
      // mark line ends with it, which left the row parity at 0 and no sample was ever red.
      act_d <= act;
      if (act_d && !act) row <= ~row;
      if (eof) begin cur_r <= sof ? wb_r : f_wr; cur_g <= sof ? wb_g : f_wg; cur_b <= sof ? wb_b : f_wb; end
    end
  end

  wire        en_n = sof ? c_ok[0] : f_en;
  wire [15:0] g0_n = sof ? (col0 == 2'd0 ? cg_r[23:8] : col0 == 2'd1 ? cg_g[23:8] : cg_b[23:8]) : f_cg[col0];
  wire [15:0] g1_n = sof ? (col1 == 2'd0 ? cg_r[23:8] : col1 == 2'd1 ? cg_g[23:8] : cg_b[23:8]) : f_cg[col1];

  // --------------------------------------------------------------- pipeline
  // s1: black level + gain select, s2: multiply, s3: round/clip RAW10, s4: RAW8
  reg [9:0]  s1_v0, s1_v1, s1_r0, s1_r1;
  reg [15:0] s1_g0, s1_g1;
  reg        s1_en;
  reg [25:0] s2_p0, s2_p1;
  reg [9:0]  s2_r0, s2_r1;
  reg        s2_en;
  reg [9:0]  s3_v0, s3_v1;
  reg [7:0]  s4_v0, s4_v1;
  reg [3:0]  sv, sl;
  reg [2:0]  su [0:3];

  function [9:0] rclip10(input [25:0] p);
    reg [26:0] t;
    begin
      t = {1'b0, p} + 27'd512;
      rclip10 = (t[26:20] != 7'd0) ? 10'd1023 : t[19:10];
    end
  endfunction
  function [7:0] to8(input [9:0] v);
    reg [10:0] t;
    begin
      t = {1'b0, v} + 11'd2;
      to8 = t[10] ? 8'd255 : t[9:2];
    end
  endfunction

  always @(posedge pix_clk) begin
    s1_v0 <= b0;  s1_v1 <= b1;  s1_r0 <= in0; s1_r1 <= in1;
    s1_g0 <= g0_n; s1_g1 <= g1_n; s1_en <= en_n;
    s2_p0 <= s1_v0 * s1_g0; s2_p1 <= s1_v1 * s1_g1;
    s2_r0 <= s1_r0; s2_r1 <= s1_r1; s2_en <= s1_en;
    s3_v0 <= s2_en ? rclip10(s2_p0) : s2_r0;
    s3_v1 <= s2_en ? rclip10(s2_p1) : s2_r1;
    s4_v0 <= to8(s3_v0); s4_v1 <= to8(s3_v1);
  end

  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      sv <= 4'd0; sl <= 4'd0; su[0] <= 3'd0; su[1] <= 3'd0; su[2] <= 3'd0; su[3] <= 3'd0;
    end else begin
      sv <= {sv[2:0], s_axis_tvalid}; sl <= {sl[2:0], s_axis_tlast};
      su[0] <= s_axis_tuser; su[1] <= su[0]; su[2] <= su[1]; su[3] <= su[2];
    end
  end

  assign m_axis_tvalid = sv[3];
  assign m_axis_tlast  = sl[3];
  assign m_axis_tuser  = su[3];
  assign m_axis_tdata  = {s4_v1, s4_v0};

  // ------------------------------------------- statistics -> APB domain
  reg        tg1, tg2, tg3;
  reg [15:0] a_frames;
  reg [31:0] a_sr, a_sg, a_sb, a_n;
  reg [11:0] a_cr, a_cg, a_cb;
  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      tg1 <= 1'b0; tg2 <= 1'b0; tg3 <= 1'b0; a_frames <= 16'd0;
      a_sr <= 0; a_sg <= 0; a_sb <= 0; a_n <= 0; a_cr <= ONE; a_cg <= ONE; a_cb <= ONE;
    end else begin
      tg1 <= tog; tg2 <= tg1; tg3 <= tg2;
      if (tg2 != tg3) begin                         // values stable since before the toggle
        a_frames <= frames; a_sr <= sum_r; a_sg <= sum_g; a_sb <= sum_b; a_n <= pix_n;
        a_cr <= cur_r; a_cg <= cur_g; a_cb <= cur_b;
      end
    end
  end

  always @* begin
    PRDATA = 32'd0;
    if (apb_rd) begin
      case (widx)
        6'd0:  PRDATA = VERSION;
        6'd1:  PRDATA = {30'd0, r_cfg[1:0]};
        6'd2:  PRDATA = {30'd0, r_cfg[3:2]};
        6'd3:  PRDATA = {22'd0, r_cfg[13:4]};
        6'd4:  PRDATA = {20'd0, r_cfg[25:14]};
        6'd5:  PRDATA = {20'd0, r_cfg[37:26]};
        6'd6:  PRDATA = {20'd0, r_cfg[49:38]};
        6'd7:  PRDATA = {20'd0, r_cfg[61:50]};
        6'd8:  PRDATA = {16'd0, a_frames};
        6'd9:  PRDATA = a_sr;
        6'd10: PRDATA = a_sg;
        6'd11: PRDATA = a_sb;
        6'd12: PRDATA = a_n;
        6'd13: PRDATA = {20'd0, a_cr};
        6'd14: PRDATA = {20'd0, a_cg};
        6'd15: PRDATA = {20'd0, a_cb};
        default: PRDATA = 32'd0;
      endcase
    end
  end

endmodule
