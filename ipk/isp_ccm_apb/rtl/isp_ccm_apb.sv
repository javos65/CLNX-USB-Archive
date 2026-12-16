// =============================================================================
// isp_ccm_apb : 3x3 colour correction matrix, AXI4-Stream RGB888 in/out,
//               2 pixels per clock (48 bit), APB3 slave for coefficients.
//
// out_c = clip8( ( m[c][0]*R + m[c][1]*G + m[c][2]*B + 512 ) >>> 10  +  off_c )
// Coefficients are signed 13 bit, 1024 = 1.0 (range -4.0 .. +3.999).
// Offsets are signed 9 bit, in 8 bit output LSB.
// Payload per beat: {B1,G1,R1,B0,G0,R0}, R in bits [7:0].
// Sideband (tvalid, tuser, tlast, tkeep, tstrobe) is delayed by 2 clocks.
// New coefficients take effect at the next start of frame (tuser[0]).
//
// Register map (byte offsets)
//   0x00 VERSION RO 0x0002_0000
//   0x04 CTRL    RW [0] ENABLE (1 = matrix, 0 = bypass), reset 1
//   0x08..0x28   RW M00 M01 M02 M10 M11 M12 M20 M21 M22  [12:0] signed, reset identity
//   0x2C OFF_R   RW [8:0] signed
//   0x30 OFF_G   RW [8:0] signed
//   0x34 OFF_B   RW [8:0] signed
// Zero wait states, pslverr is always 0. PCLK and pix_clk may be asynchronous.
// =============================================================================
module isp_ccm_apb (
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
    input  wire [47:0] s_axis_tdata,
    input  wire        s_axis_tlast,
    input  wire [2:0]  s_axis_tuser,
    input  wire [6:0]  s_axis_tkeep,
    input  wire [6:0]  s_axis_tstrobe,
    output wire        s_axis_tready,

    output wire        m_axis_tvalid,
    output wire [47:0] m_axis_tdata,
    output wire        m_axis_tlast,
    output wire [2:0]  m_axis_tuser,
    output wire [6:0]  m_axis_tkeep,
    output wire [6:0]  m_axis_tstrobe
);

  localparam [31:0] VERSION = 32'h0002_0000;
  localparam [12:0] ONE     = 13'sd1024;
  localparam [144:0] CFG_RST = {27'd0,
                                ONE, 13'd0, 13'd0, 13'd0, ONE, 13'd0, 13'd0, 13'd0, ONE, 1'b1};
  // vector layout: [0] enable, [13:1] m00, [26:14] m01, ... [117:105] m22,
  //                [126:118] off_r, [135:127] off_g, [144:136] off_b

  assign PREADY        = 1'b1;
  assign PSLVERR       = 1'b0;
  assign s_axis_tready = 1'b1;

  // ------------------------------------------------------------ APB registers
  reg [144:0] r_cfg;
  wire apb_wr = PSEL & PENABLE & PWRITE;
  wire apb_rd = PSEL & ~PWRITE;
  wire [5:0] widx = PADDR[7:2];

  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) r_cfg <= CFG_RST;
    else if (apb_wr) begin
      if (widx == 6'd1)                          r_cfg[0] <= PWDATA[0];
      else if (widx >= 6'd2 && widx <= 6'd10)    r_cfg[1 + 13*(widx-6'd2) +: 13] <= PWDATA[12:0];
      else if (widx >= 6'd11 && widx <= 6'd13)   r_cfg[118 + 9*(widx-6'd11) +: 9] <= PWDATA[8:0];
    end
  end

  always @* begin
    PRDATA = 32'd0;
    if (apb_rd) begin
      if (widx == 6'd0)                          PRDATA = VERSION;
      else if (widx == 6'd1)                     PRDATA = {31'd0, r_cfg[0]};
      else if (widx >= 6'd2 && widx <= 6'd10)    PRDATA = {{19{r_cfg[1 + 13*(widx-6'd2) + 12]}}, r_cfg[1 + 13*(widx-6'd2) +: 13]};
      else if (widx >= 6'd11 && widx <= 6'd13)   PRDATA = {{23{r_cfg[118 + 9*(widx-6'd11) + 8]}}, r_cfg[118 + 9*(widx-6'd11) +: 9]};
    end
  end

  // ------------------------------------------------ config -> pixel domain
  reg [144:0] c_s1, c_s2, c_prev, c_ok, c_lat;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      c_s1 <= CFG_RST; c_s2 <= CFG_RST; c_prev <= CFG_RST; c_ok <= CFG_RST;
    end else begin
      c_s1 <= r_cfg; c_s2 <= c_s1; c_prev <= c_s2;
      if (c_s2 == c_prev) c_ok <= c_s2;
    end
  end

  wire sof_in = s_axis_tvalid & s_axis_tuser[0];
  wire [144:0] cfg_eff = sof_in ? c_ok : c_lat;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) c_lat <= CFG_RST;
    else            c_lat <= cfg_eff;
  end

  wire              en = cfg_eff[0];
  wire signed [12:0] m [0:8];
  genvar gi;
  generate for (gi = 0; gi < 9; gi = gi + 1) begin : g_m
    assign m[gi] = cfg_eff[1 + 13*gi +: 13];
  end endgenerate
  wire signed [8:0] off [0:2];
  generate for (gi = 0; gi < 3; gi = gi + 1) begin : g_o
    assign off[gi] = cfg_eff[118 + 9*gi +: 9];
  end endgenerate

  // ---------------------------------------------------------------- pipeline
  // stage 1: products (registered), stage 2: sum + round + shift + offset + clip
  reg signed [21:0] p [0:1][0:8];
  reg signed [8:0]  o1 [0:2];
  reg        en1, v1, l1, v2, l2;
  reg [2:0]  u1, u2;
  reg [6:0]  k1, t1, k2, t2;
  reg [47:0] d1, res;

  wire signed [9:0] px [0:1][0:2];
  genvar gq, gc;
  generate for (gq = 0; gq < 2; gq = gq + 1) begin : g_q
    for (gc = 0; gc < 3; gc = gc + 1) begin : g_c
      assign px[gq][gc] = {2'b00, s_axis_tdata[24*gq + 8*gc +: 8]};
    end
  end endgenerate

  integer q, c;
  always @(posedge pix_clk) begin
    for (q = 0; q < 2; q = q + 1)
      for (c = 0; c < 9; c = c + 1)
        p[q][c] <= px[q][c % 3] * m[c];
    for (c = 0; c < 3; c = c + 1) o1[c] <= off[c];
    d1 <= s_axis_tdata;
  end

  reg signed [24:0] sum;
  reg signed [25:0] fin;
  reg [47:0] r2;
  integer qq, cc;
  always @* begin
    r2 = d1;
    sum = 25'sd0; fin = 26'sd0;
    for (qq = 0; qq < 2; qq = qq + 1)
      for (cc = 0; cc < 3; cc = cc + 1) begin
        sum = p[qq][3*cc] + p[qq][3*cc+1] + p[qq][3*cc+2] + 25'sd512;
        fin = (sum >>> 10) + o1[cc];
        if (en1) begin
          if (fin < 0)        r2[24*qq + 8*cc +: 8] = 8'd0;
          else if (fin > 255) r2[24*qq + 8*cc +: 8] = 8'd255;
          else                r2[24*qq + 8*cc +: 8] = fin[7:0];
        end
      end
  end

  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      v1 <= 1'b0; v2 <= 1'b0; l1 <= 1'b0; l2 <= 1'b0;
      u1 <= 3'd0; u2 <= 3'd0; k1 <= 7'd0; k2 <= 7'd0; t1 <= 7'd0; t2 <= 7'd0;
      en1 <= 1'b1;
    end else begin
      v1 <= s_axis_tvalid; l1 <= s_axis_tlast; u1 <= s_axis_tuser;
      k1 <= s_axis_tkeep;  t1 <= s_axis_tstrobe; en1 <= en;
      v2 <= v1; l2 <= l1; u2 <= u1; k2 <= k1; t2 <= t1;
    end
  end
  always @(posedge pix_clk) res <= r2;

  assign m_axis_tvalid  = v2;
  assign m_axis_tdata   = res;
  assign m_axis_tlast   = l2;
  assign m_axis_tuser   = u2;
  assign m_axis_tkeep   = k2;
  assign m_axis_tstrobe = t2;

endmodule

