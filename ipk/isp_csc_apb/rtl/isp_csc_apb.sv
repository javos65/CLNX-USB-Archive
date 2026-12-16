// =============================================================================
// isp_csc_apb : colour space converter RGB888 -> YUV422 (YCbCr 4:2:2),
//               AXI4-Stream, 2 pixels per clock in and out, APB3 control.
//
// In : s_axis_tdata[47:0] = {B1,G1,R1,B0,G0,R0}, R in [7:0]  (from isp_gamma)
// Out: m_axis_tdata[31:0] = {V,Y1,U,Y0}  (YUY2 byte order: byte0 Y0, byte1 U,
//      byte2 Y1, byte3 V). CTRL.SWAP_UV exchanges U and V.
//
//   Y = (CY0*R + CY1*G + CY2*B + 512) >> 10 + OFF_Y      clamped to 0..255
//   U = (CU0*R + CU1*G + CU2*B + 512) >> 10 + OFF_U
//   V = (CV0*R + CV1*G + CV2*B + 512) >> 10 + OFF_V
// Coefficients signed 12 bit Q2.10 (1024 = 1.0, range -2.0 .. +1.999).
// Y is computed for both pixels. U and V are computed once per pixel pair from
// the average of the two pixels (CTRL.AVG = 1), or from pixel 0 (U) and
// pixel 1 (V) like the old Lattice converter (CTRL.AVG = 0).
// Reset values: BT.601 limited range (Y 16..235, U/V 16..240), enabled, so the
// video works without software.
// CTRL.ENABLE = 0 outputs Y = G, U = V = 128 (grey test of the stream path).
//
// Register map (byte offsets)
//   0x00 VERSION RO 0x0006_0000
//   0x04 CTRL    RW [0] ENABLE (reset 1) [1] AVG (reset 1) [2] SWAP_UV (reset 0)
//   0x08 CY0  0x0C CY1  0x10 CY2   RW [11:0] signed Q2.10
//   0x14 CU0  0x18 CU1  0x1C CU2
//   0x20 CV0  0x24 CV1  0x28 CV2
//   0x2C OFF_Y 0x30 OFF_U 0x34 OFF_V RW [8:0] signed offset added after scaling
//   0x38 FRAMES  RO [15:0] frames converted (pixel domain, for debug only)
// The pixel domain copies all settings at each start of frame, so a frame never
// mixes old and new coefficients. Zero wait states, PSLVERR = 0.
// Latency 3 clocks, sideband delayed with the data, tready always 1.
// =============================================================================
module isp_csc_apb (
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
    output wire [31:0] m_axis_tdata,
    output wire        m_axis_tlast,
    output wire [2:0]  m_axis_tuser,
    output wire [6:0]  m_axis_tkeep,
    output wire [6:0]  m_axis_tstrobe
);

  localparam [31:0] VERSION = 32'h0006_0000;

  assign PREADY        = 1'b1;
  assign PSLVERR       = 1'b0;
  assign s_axis_tready = 1'b1;

  // ------------------------------------------------------------ APB registers
  wire       apb_wr = PSEL & PENABLE & PWRITE;
  wire       apb_rd = PSEL & ~PWRITE;
  wire [5:0] widx   = PADDR[7:2];

  reg [2:0]         r_ctrl;
  reg signed [11:0] r_c [0:8];   // CY0..2, CU0..2, CV0..2
  reg signed [8:0]  r_off [0:2]; // OFF_Y, OFF_U, OFF_V

  integer i;
  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      r_ctrl   <= 3'b011;
      r_c[0]   <= 12'sd263;  r_c[1] <= 12'sd516;   r_c[2] <= 12'sd100;   // Y
      r_c[3]   <= -12'sd152; r_c[4] <= -12'sd298;  r_c[5] <= 12'sd450;   // U (Cb)
      r_c[6]   <= 12'sd450;  r_c[7] <= -12'sd377;  r_c[8] <= -12'sd73;   // V (Cr)
      r_off[0] <= 9'sd16;    r_off[1] <= 9'sd128;  r_off[2] <= 9'sd128;
    end else if (apb_wr) begin
      if (widx == 6'd1) r_ctrl <= PWDATA[2:0];
      for (i = 0; i < 9; i = i + 1)
        if (widx == 6'd2 + i) r_c[i] <= PWDATA[11:0];
      for (i = 0; i < 3; i = i + 1)
        if (widx == 6'd11 + i) r_off[i] <= PWDATA[8:0];
    end
  end

  // ---------------------------------------- settings copied at start of frame
  wire sof_in = s_axis_tvalid & s_axis_tuser[0];

  reg [2:0]         p_ctrl;
  reg signed [11:0] p_c [0:8];
  reg signed [8:0]  p_off [0:2];
  reg               p_loaded;
  reg [15:0]        frames;

  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      p_loaded <= 1'b0;
      frames   <= 16'd0;
      p_ctrl   <= 3'b011;
      p_c[0]   <= 12'sd263;  p_c[1] <= 12'sd516;   p_c[2] <= 12'sd100;
      p_c[3]   <= -12'sd152; p_c[4] <= -12'sd298;  p_c[5] <= 12'sd450;
      p_c[6]   <= 12'sd450;  p_c[7] <= -12'sd377;  p_c[8] <= -12'sd73;
      p_off[0] <= 9'sd16;    p_off[1] <= 9'sd128;  p_off[2] <= 9'sd128;
    end else if (sof_in) begin
      p_loaded <= 1'b1;
      frames   <= frames + 16'd1;
      p_ctrl   <= r_ctrl;
      for (i = 0; i < 9; i = i + 1) p_c[i]   <= r_c[i];
      for (i = 0; i < 3; i = i + 1) p_off[i] <= r_off[i];
    end
  end

  // --------------------------------------------------------------- pipeline
  // stage 1: split pixels, chroma source
  wire [7:0] r0 = s_axis_tdata[7:0],   g0 = s_axis_tdata[15:8],  b0 = s_axis_tdata[23:16];
  wire [7:0] r1 = s_axis_tdata[31:24], g1 = s_axis_tdata[39:32], b1 = s_axis_tdata[47:40];

  wire [8:0] sr = r0 + r1 + 9'd1, sg = g0 + g1 + 9'd1, sb = b0 + b1 + 9'd1;

  reg [7:0] s1_r0, s1_g0, s1_b0, s1_r1, s1_g1, s1_b1;
  reg [7:0] s1_ur, s1_ug, s1_ub, s1_vr, s1_vg, s1_vb;
  always @(posedge pix_clk) begin
    s1_r0 <= r0; s1_g0 <= g0; s1_b0 <= b0;
    s1_r1 <= r1; s1_g1 <= g1; s1_b1 <= b1;
    if (p_ctrl[1]) begin
      s1_ur <= sr[8:1]; s1_ug <= sg[8:1]; s1_ub <= sb[8:1];
      s1_vr <= sr[8:1]; s1_vg <= sg[8:1]; s1_vb <= sb[8:1];
    end else begin
      s1_ur <= r0; s1_ug <= g0; s1_ub <= b0;
      s1_vr <= r1; s1_vg <= g1; s1_vb <= b1;
    end
  end

  // stage 2: 12 products, signed 12 x unsigned 8 -> signed 21
  function signed [20:0] mulc(input signed [11:0] c, input [7:0] p);
    mulc = c * $signed({1'b0, p});
  endfunction

  reg signed [20:0] m_y0 [0:2], m_y1 [0:2], m_u [0:2], m_v [0:2];
  always @(posedge pix_clk) begin
    m_y0[0] <= mulc(p_c[0], s1_r0); m_y0[1] <= mulc(p_c[1], s1_g0); m_y0[2] <= mulc(p_c[2], s1_b0);
    m_y1[0] <= mulc(p_c[0], s1_r1); m_y1[1] <= mulc(p_c[1], s1_g1); m_y1[2] <= mulc(p_c[2], s1_b1);
    m_u[0]  <= mulc(p_c[3], s1_ur); m_u[1]  <= mulc(p_c[4], s1_ug); m_u[2]  <= mulc(p_c[5], s1_ub);
    m_v[0]  <= mulc(p_c[6], s1_vr); m_v[1]  <= mulc(p_c[7], s1_vg); m_v[2]  <= mulc(p_c[8], s1_vb);
  end

  reg [7:0] s2_g0, s2_g1;   // for ENABLE = 0
  always @(posedge pix_clk) begin
    s2_g0 <= s1_g0; s2_g1 <= s1_g1;
  end

  // stage 3: sum, round, offset, clamp
  function [7:0] fin(input signed [20:0] a, input signed [20:0] b, input signed [20:0] c,
                     input signed [8:0] off);
    reg signed [23:0] s;
    reg signed [13:0] q;
    begin
      s = a + b + c + 24'sd512;
      q = (s >>> 10) + off;
      if (q < 0)        fin = 8'd0;
      else if (q > 255) fin = 8'd255;
      else              fin = q[7:0];
    end
  endfunction

  reg [31:0] s3_data;
  always @(posedge pix_clk) begin
    if (p_ctrl[0]) begin
      if (p_ctrl[2])
        s3_data <= {fin(m_u[0], m_u[1], m_u[2], p_off[1]), fin(m_y1[0], m_y1[1], m_y1[2], p_off[0]),
                    fin(m_v[0], m_v[1], m_v[2], p_off[2]), fin(m_y0[0], m_y0[1], m_y0[2], p_off[0])};
      else
        s3_data <= {fin(m_v[0], m_v[1], m_v[2], p_off[2]), fin(m_y1[0], m_y1[1], m_y1[2], p_off[0]),
                    fin(m_u[0], m_u[1], m_u[2], p_off[1]), fin(m_y0[0], m_y0[1], m_y0[2], p_off[0])};
    end else begin
      s3_data <= {8'd128, s2_g1, 8'd128, s2_g0};
    end
  end

  // sideband, 3 clocks
  reg [2:0] v_d, l_d;
  reg [2:0] u_d [0:2];
  reg [6:0] k_d [0:2], t_d [0:2];
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      v_d <= 3'd0; l_d <= 3'd0;
      for (i = 0; i < 3; i = i + 1) begin u_d[i] <= 3'd0; k_d[i] <= 7'd0; t_d[i] <= 7'd0; end
    end else begin
      v_d <= {v_d[1:0], s_axis_tvalid};
      l_d <= {l_d[1:0], s_axis_tlast};
      u_d[0] <= s_axis_tuser;   u_d[1] <= u_d[0]; u_d[2] <= u_d[1];
      k_d[0] <= s_axis_tkeep;   k_d[1] <= k_d[0]; k_d[2] <= k_d[1];
      t_d[0] <= s_axis_tstrobe; t_d[1] <= t_d[0]; t_d[2] <= t_d[1];
    end
  end

  assign m_axis_tvalid  = v_d[2];
  assign m_axis_tdata   = s3_data;
  assign m_axis_tlast   = l_d[2];
  assign m_axis_tuser   = u_d[2];
  assign m_axis_tkeep   = k_d[2];
  assign m_axis_tstrobe = t_d[2];

  // ------------------------------------------------------------- read mux
  always @* begin
    PRDATA = 32'd0;
    if (apb_rd) begin
      if (widx == 6'd0)                      PRDATA = VERSION;
      else if (widx == 6'd1)                 PRDATA = {29'd0, r_ctrl};
      else if (widx >= 6'd2 && widx <= 6'd10) PRDATA = {{20{r_c[widx-2][11]}}, r_c[widx-2]};
      else if (widx >= 6'd11 && widx <= 6'd13) PRDATA = {{23{r_off[widx-11][8]}}, r_off[widx-11]};
      else if (widx == 6'd14)                PRDATA = {16'd0, frames};
    end
  end

endmodule
