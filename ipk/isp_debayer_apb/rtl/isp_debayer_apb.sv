// =============================================================================
// isp_debayer_apb : RAW10/RAW8 to RGB888 demosaic block with an APB3 slave.
//
// Streams: AXI4-Stream in (2 pixels per clock, 8 bit) on pixel clock pclk_pix,
//          AXI4-Stream out (2 x RGB888 = 48 bit) on the same clock.
// Control: APB slave on PCLK. PCLK and the pixel clock may be asynchronous;
//          configuration crosses with a two-flop synchroniser and a stability
//          filter, status crosses as Gray code.
//
// Register map (32 bit, word addressed, offsets in bytes)
//   0x00 VERSION  RO  0x0001_0000
//   0x04 CTRL     RW  [0] ENABLE (1 = demosaic, 0 = raw replicated to RGB)
//   0x08 PATTERN  RW  [1:0] position of the red sample {row, col}:
//                        0 RGGB, 1 GRBG, 2 GBRG, 3 BGGR. Applied at next frame.
//   0x0C STATUS   RO  [15:0] frame counter, [16] line buffer overflow
//   0x10 WIDTH    RO  [AW:0] pixel pairs per line seen on the last frame
// Zero wait states, pslverr is always 0.
// =============================================================================
module isp_debayer_apb #(
    parameter AW              = 10,         // line buffer depth 2**AW pairs
    parameter DEFAULT_PATTERN = 2'd3,       // BGGR: IMX219 with 0x0172=0x03 (H+V flip)
    parameter DEFAULT_ENABLE  = 1'b1
) (
    // APB3 slave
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

    // Pixel domain
    input  wire        pix_clk,
    input  wire        pix_rst_n,

    input  wire        s_axis_tvalid,
    input  wire [15:0] s_axis_tdata,
    input  wire        s_axis_tlast,
    input  wire [2:0]  s_axis_tuser,
    output wire        s_axis_tready,

    output wire        m_axis_tvalid,
    output wire [47:0] m_axis_tdata,
    output wire        m_axis_tlast,
    output wire [2:0]  m_axis_tuser,
    output wire [6:0]  m_axis_tkeep,
    output wire [6:0]  m_axis_tstrobe
);

  localparam [31:0] VERSION = 32'h0001_0000;

  assign PREADY  = 1'b1;
  assign PSLVERR = 1'b0;

  // ------------------------------------------------------------ APB registers
  reg        r_enable;
  reg [1:0]  r_pattern;

  wire apb_wr = PSEL & PENABLE & PWRITE;
  wire apb_rd = PSEL & ~PWRITE;

  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      r_enable  <= DEFAULT_ENABLE;
      r_pattern <= DEFAULT_PATTERN;
    end else if (apb_wr) begin
      case (PADDR[7:2])
        6'h01: r_enable  <= PWDATA[0];
        6'h02: r_pattern <= PWDATA[1:0];
        default: ;
      endcase
    end
  end

  // ------------------------------------------------ config -> pixel domain
  reg [2:0] cfg_s1, cfg_s2, cfg_prev, cfg_ok;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      cfg_s1 <= {DEFAULT_PATTERN, DEFAULT_ENABLE};
      cfg_s2 <= {DEFAULT_PATTERN, DEFAULT_ENABLE};
      cfg_prev <= {DEFAULT_PATTERN, DEFAULT_ENABLE};
      cfg_ok   <= {DEFAULT_PATTERN, DEFAULT_ENABLE};
    end else begin
      cfg_s1   <= {r_pattern, r_enable};
      cfg_s2   <= cfg_s1;
      cfg_prev <= cfg_s2;
      if (cfg_s2 == cfg_prev) cfg_ok <= cfg_s2;      // only take a stable value
    end
  end

  // --------------------------------------------------------------- the core
  wire [15:0] frame_cnt;
  wire [AW:0] width_pairs;
  wire        err_ovf;

  isp_debayer_core #(.AW(AW)) u_core (
    .clk(pix_clk), .rst_n(pix_rst_n),
    .cfg_pattern(cfg_ok[2:1]), .cfg_enable(cfg_ok[0]),
    .s_tvalid(s_axis_tvalid), .s_tdata(s_axis_tdata),
    .s_tlast(s_axis_tlast), .s_tuser(s_axis_tuser), .s_tready(s_axis_tready),
    .m_tvalid(m_axis_tvalid), .m_tdata(m_axis_tdata),
    .m_tlast(m_axis_tlast), .m_tuser(m_axis_tuser),
    .m_tkeep(m_axis_tkeep), .m_tstrobe(m_axis_tstrobe),
    .frame_cnt(frame_cnt), .width_pairs(width_pairs), .err_overflow(err_ovf));

  // ------------------------------------------------ status -> APB domain
  // frame counter as Gray code, width and overflow as slowly changing values
  // read twice and accepted only when two reads agree.
  reg [15:0] fc_gray;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) fc_gray <= 16'd0;
    else            fc_gray <= frame_cnt ^ (frame_cnt >> 1);
  end

  reg [15:0] fc_g1, fc_g2;
  reg [AW:0] w_s1, w_s2, w_prev, w_ok;
  reg        e_s1, e_s2;
  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      fc_g1 <= 16'd0; fc_g2 <= 16'd0;
      w_s1 <= {(AW+1){1'b0}}; w_s2 <= {(AW+1){1'b0}};
      w_prev <= {(AW+1){1'b0}}; w_ok <= {(AW+1){1'b0}};
      e_s1 <= 1'b0; e_s2 <= 1'b0;
    end else begin
      fc_g1 <= fc_gray; fc_g2 <= fc_g1;
      w_s1 <= width_pairs; w_s2 <= w_s1; w_prev <= w_s2;
      if (w_s2 == w_prev) w_ok <= w_s2;
      e_s1 <= err_ovf; e_s2 <= e_s1;
    end
  end

  function [15:0] gray2bin(input [15:0] g);
    integer i;
    begin
      gray2bin[15] = g[15];
      for (i = 14; i >= 0; i = i - 1) gray2bin[i] = gray2bin[i+1] ^ g[i];
    end
  endfunction

  always @* begin
    PRDATA = 32'd0;
    if (apb_rd) begin
      case (PADDR[7:2])
        6'h00: PRDATA = VERSION;
        6'h01: PRDATA = {31'd0, r_enable};
        6'h02: PRDATA = {30'd0, r_pattern};
        6'h03: PRDATA = {15'd0, e_s2, gray2bin(fc_g2)};
        6'h04: PRDATA = {{(31-AW){1'b0}}, w_ok};
        default: PRDATA = 32'd0;
      endcase
    end
  end

endmodule
