// =============================================================================
// isp_gamma_apb : gamma / tone mapping, one 256 x 8 lookup table per colour,
//                 AXI4-Stream RGB888 in/out, 2 pixels per clock (48 bit), APB3.
//
// out_c = LUT_c[in_c]. Payload {B1,G1,R1,B0,G0,R0}, R in [7:0].
// After reset the tables load the sRGB transfer curve by themselves (256 PCLK
// cycles, CTRL.BUSY = 1, pixels pass unchanged meanwhile), so the block works
// without software. Every table entry can be written and read back over APB.
// Each colour uses two RAM copies (one per pixel of a pair); the APB port writes
// both copies and reads copy 0.
// Latency 2 clocks, sideband delayed with the data, tready always 1.
//
// Register map (byte offsets)
//   0x00 VERSION   RO 0x0005_0000
//   0x04 CTRL      RW [0] ENABLE (1 = tables applied, 0 = bypass), reset 1
//                  RO [8] BUSY (default table being loaded)
//   0x08 LUT_SEL   RW [1:0] table: 0 R, 1 G, 2 B, 3 all (write all three, read R)
//   0x0C LUT_INDEX RW [7:0] table entry for LUT_DATA
//   0x10 LUT_DATA  RW [7:0] write: entry LUT_INDEX of the selected table(s),
//                  then LUT_INDEX increments; read: entry LUT_INDEX
//                  (valid one PCLK after LUT_INDEX was written)
//   0x14 RESTORE   WO write 1: reload the sRGB curve into all tables
// Zero wait states, PSLVERR = 0. PCLK and pix_clk may be asynchronous.
// =============================================================================
module isp_gamma_apb (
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

  localparam [31:0] VERSION = 32'h0005_0000;

  assign PREADY        = 1'b1;
  assign PSLVERR       = 1'b0;
  assign s_axis_tready = 1'b1;

  // sRGB transfer curve, round(255 * srgb(i / 255))
  function [7:0] gamma_def(input [7:0] i);
    begin
      case (i)
        8'd0: gamma_def = 8'd0;
        8'd1: gamma_def = 8'd13;
        8'd2: gamma_def = 8'd22;
        8'd3: gamma_def = 8'd28;
        8'd4: gamma_def = 8'd34;
        8'd5: gamma_def = 8'd38;
        8'd6: gamma_def = 8'd42;
        8'd7: gamma_def = 8'd46;
        8'd8: gamma_def = 8'd50;
        8'd9: gamma_def = 8'd53;
        8'd10: gamma_def = 8'd56;
        8'd11: gamma_def = 8'd59;
        8'd12: gamma_def = 8'd61;
        8'd13: gamma_def = 8'd64;
        8'd14: gamma_def = 8'd66;
        8'd15: gamma_def = 8'd69;
        8'd16: gamma_def = 8'd71;
        8'd17: gamma_def = 8'd73;
        8'd18: gamma_def = 8'd75;
        8'd19: gamma_def = 8'd77;
        8'd20: gamma_def = 8'd79;
        8'd21: gamma_def = 8'd81;
        8'd22: gamma_def = 8'd83;
        8'd23: gamma_def = 8'd85;
        8'd24: gamma_def = 8'd86;
        8'd25: gamma_def = 8'd88;
        8'd26: gamma_def = 8'd90;
        8'd27: gamma_def = 8'd92;
        8'd28: gamma_def = 8'd93;
        8'd29: gamma_def = 8'd95;
        8'd30: gamma_def = 8'd96;
        8'd31: gamma_def = 8'd98;
        8'd32: gamma_def = 8'd99;
        8'd33: gamma_def = 8'd101;
        8'd34: gamma_def = 8'd102;
        8'd35: gamma_def = 8'd104;
        8'd36: gamma_def = 8'd105;
        8'd37: gamma_def = 8'd106;
        8'd38: gamma_def = 8'd108;
        8'd39: gamma_def = 8'd109;
        8'd40: gamma_def = 8'd110;
        8'd41: gamma_def = 8'd112;
        8'd42: gamma_def = 8'd113;
        8'd43: gamma_def = 8'd114;
        8'd44: gamma_def = 8'd115;
        8'd45: gamma_def = 8'd117;
        8'd46: gamma_def = 8'd118;
        8'd47: gamma_def = 8'd119;
        8'd48: gamma_def = 8'd120;
        8'd49: gamma_def = 8'd121;
        8'd50: gamma_def = 8'd122;
        8'd51: gamma_def = 8'd124;
        8'd52: gamma_def = 8'd125;
        8'd53: gamma_def = 8'd126;
        8'd54: gamma_def = 8'd127;
        8'd55: gamma_def = 8'd128;
        8'd56: gamma_def = 8'd129;
        8'd57: gamma_def = 8'd130;
        8'd58: gamma_def = 8'd131;
        8'd59: gamma_def = 8'd132;
        8'd60: gamma_def = 8'd133;
        8'd61: gamma_def = 8'd134;
        8'd62: gamma_def = 8'd135;
        8'd63: gamma_def = 8'd136;
        8'd64: gamma_def = 8'd137;
        8'd65: gamma_def = 8'd138;
        8'd66: gamma_def = 8'd139;
        8'd67: gamma_def = 8'd140;
        8'd68: gamma_def = 8'd141;
        8'd69: gamma_def = 8'd142;
        8'd70: gamma_def = 8'd143;
        8'd71: gamma_def = 8'd144;
        8'd72: gamma_def = 8'd145;
        8'd73: gamma_def = 8'd146;
        8'd74: gamma_def = 8'd147;
        8'd75: gamma_def = 8'd148;
        8'd76: gamma_def = 8'd148;
        8'd77: gamma_def = 8'd149;
        8'd78: gamma_def = 8'd150;
        8'd79: gamma_def = 8'd151;
        8'd80: gamma_def = 8'd152;
        8'd81: gamma_def = 8'd153;
        8'd82: gamma_def = 8'd154;
        8'd83: gamma_def = 8'd155;
        8'd84: gamma_def = 8'd155;
        8'd85: gamma_def = 8'd156;
        8'd86: gamma_def = 8'd157;
        8'd87: gamma_def = 8'd158;
        8'd88: gamma_def = 8'd159;
        8'd89: gamma_def = 8'd159;
        8'd90: gamma_def = 8'd160;
        8'd91: gamma_def = 8'd161;
        8'd92: gamma_def = 8'd162;
        8'd93: gamma_def = 8'd163;
        8'd94: gamma_def = 8'd163;
        8'd95: gamma_def = 8'd164;
        8'd96: gamma_def = 8'd165;
        8'd97: gamma_def = 8'd166;
        8'd98: gamma_def = 8'd167;
        8'd99: gamma_def = 8'd167;
        8'd100: gamma_def = 8'd168;
        8'd101: gamma_def = 8'd169;
        8'd102: gamma_def = 8'd170;
        8'd103: gamma_def = 8'd170;
        8'd104: gamma_def = 8'd171;
        8'd105: gamma_def = 8'd172;
        8'd106: gamma_def = 8'd173;
        8'd107: gamma_def = 8'd173;
        8'd108: gamma_def = 8'd174;
        8'd109: gamma_def = 8'd175;
        8'd110: gamma_def = 8'd175;
        8'd111: gamma_def = 8'd176;
        8'd112: gamma_def = 8'd177;
        8'd113: gamma_def = 8'd178;
        8'd114: gamma_def = 8'd178;
        8'd115: gamma_def = 8'd179;
        8'd116: gamma_def = 8'd180;
        8'd117: gamma_def = 8'd180;
        8'd118: gamma_def = 8'd181;
        8'd119: gamma_def = 8'd182;
        8'd120: gamma_def = 8'd182;
        8'd121: gamma_def = 8'd183;
        8'd122: gamma_def = 8'd184;
        8'd123: gamma_def = 8'd185;
        8'd124: gamma_def = 8'd185;
        8'd125: gamma_def = 8'd186;
        8'd126: gamma_def = 8'd187;
        8'd127: gamma_def = 8'd187;
        8'd128: gamma_def = 8'd188;
        8'd129: gamma_def = 8'd189;
        8'd130: gamma_def = 8'd189;
        8'd131: gamma_def = 8'd190;
        8'd132: gamma_def = 8'd190;
        8'd133: gamma_def = 8'd191;
        8'd134: gamma_def = 8'd192;
        8'd135: gamma_def = 8'd192;
        8'd136: gamma_def = 8'd193;
        8'd137: gamma_def = 8'd194;
        8'd138: gamma_def = 8'd194;
        8'd139: gamma_def = 8'd195;
        8'd140: gamma_def = 8'd196;
        8'd141: gamma_def = 8'd196;
        8'd142: gamma_def = 8'd197;
        8'd143: gamma_def = 8'd197;
        8'd144: gamma_def = 8'd198;
        8'd145: gamma_def = 8'd199;
        8'd146: gamma_def = 8'd199;
        8'd147: gamma_def = 8'd200;
        8'd148: gamma_def = 8'd200;
        8'd149: gamma_def = 8'd201;
        8'd150: gamma_def = 8'd202;
        8'd151: gamma_def = 8'd202;
        8'd152: gamma_def = 8'd203;
        8'd153: gamma_def = 8'd203;
        8'd154: gamma_def = 8'd204;
        8'd155: gamma_def = 8'd205;
        8'd156: gamma_def = 8'd205;
        8'd157: gamma_def = 8'd206;
        8'd158: gamma_def = 8'd206;
        8'd159: gamma_def = 8'd207;
        8'd160: gamma_def = 8'd208;
        8'd161: gamma_def = 8'd208;
        8'd162: gamma_def = 8'd209;
        8'd163: gamma_def = 8'd209;
        8'd164: gamma_def = 8'd210;
        8'd165: gamma_def = 8'd210;
        8'd166: gamma_def = 8'd211;
        8'd167: gamma_def = 8'd212;
        8'd168: gamma_def = 8'd212;
        8'd169: gamma_def = 8'd213;
        8'd170: gamma_def = 8'd213;
        8'd171: gamma_def = 8'd214;
        8'd172: gamma_def = 8'd214;
        8'd173: gamma_def = 8'd215;
        8'd174: gamma_def = 8'd215;
        8'd175: gamma_def = 8'd216;
        8'd176: gamma_def = 8'd216;
        8'd177: gamma_def = 8'd217;
        8'd178: gamma_def = 8'd218;
        8'd179: gamma_def = 8'd218;
        8'd180: gamma_def = 8'd219;
        8'd181: gamma_def = 8'd219;
        8'd182: gamma_def = 8'd220;
        8'd183: gamma_def = 8'd220;
        8'd184: gamma_def = 8'd221;
        8'd185: gamma_def = 8'd221;
        8'd186: gamma_def = 8'd222;
        8'd187: gamma_def = 8'd222;
        8'd188: gamma_def = 8'd223;
        8'd189: gamma_def = 8'd223;
        8'd190: gamma_def = 8'd224;
        8'd191: gamma_def = 8'd224;
        8'd192: gamma_def = 8'd225;
        8'd193: gamma_def = 8'd226;
        8'd194: gamma_def = 8'd226;
        8'd195: gamma_def = 8'd227;
        8'd196: gamma_def = 8'd227;
        8'd197: gamma_def = 8'd228;
        8'd198: gamma_def = 8'd228;
        8'd199: gamma_def = 8'd229;
        8'd200: gamma_def = 8'd229;
        8'd201: gamma_def = 8'd230;
        8'd202: gamma_def = 8'd230;
        8'd203: gamma_def = 8'd231;
        8'd204: gamma_def = 8'd231;
        8'd205: gamma_def = 8'd232;
        8'd206: gamma_def = 8'd232;
        8'd207: gamma_def = 8'd233;
        8'd208: gamma_def = 8'd233;
        8'd209: gamma_def = 8'd234;
        8'd210: gamma_def = 8'd234;
        8'd211: gamma_def = 8'd235;
        8'd212: gamma_def = 8'd235;
        8'd213: gamma_def = 8'd236;
        8'd214: gamma_def = 8'd236;
        8'd215: gamma_def = 8'd237;
        8'd216: gamma_def = 8'd237;
        8'd217: gamma_def = 8'd238;
        8'd218: gamma_def = 8'd238;
        8'd219: gamma_def = 8'd238;
        8'd220: gamma_def = 8'd239;
        8'd221: gamma_def = 8'd239;
        8'd222: gamma_def = 8'd240;
        8'd223: gamma_def = 8'd240;
        8'd224: gamma_def = 8'd241;
        8'd225: gamma_def = 8'd241;
        8'd226: gamma_def = 8'd242;
        8'd227: gamma_def = 8'd242;
        8'd228: gamma_def = 8'd243;
        8'd229: gamma_def = 8'd243;
        8'd230: gamma_def = 8'd244;
        8'd231: gamma_def = 8'd244;
        8'd232: gamma_def = 8'd245;
        8'd233: gamma_def = 8'd245;
        8'd234: gamma_def = 8'd246;
        8'd235: gamma_def = 8'd246;
        8'd236: gamma_def = 8'd246;
        8'd237: gamma_def = 8'd247;
        8'd238: gamma_def = 8'd247;
        8'd239: gamma_def = 8'd248;
        8'd240: gamma_def = 8'd248;
        8'd241: gamma_def = 8'd249;
        8'd242: gamma_def = 8'd249;
        8'd243: gamma_def = 8'd250;
        8'd244: gamma_def = 8'd250;
        8'd245: gamma_def = 8'd251;
        8'd246: gamma_def = 8'd251;
        8'd247: gamma_def = 8'd251;
        8'd248: gamma_def = 8'd252;
        8'd249: gamma_def = 8'd252;
        8'd250: gamma_def = 8'd253;
        8'd251: gamma_def = 8'd253;
        8'd252: gamma_def = 8'd254;
        8'd253: gamma_def = 8'd254;
        8'd254: gamma_def = 8'd255;
        8'd255: gamma_def = 8'd255;
        default: gamma_def = 8'd0;
      endcase
    end
  endfunction

  // ------------------------------------------------------------ APB registers
  wire apb_wr = PSEL & PENABLE & PWRITE;
  wire apb_rd = PSEL & ~PWRITE;
  wire [5:0] widx = PADDR[7:2];

  reg        r_enable;
  reg [1:0]  r_sel;
  reg [7:0]  r_index;
  reg        busy;
  reg [7:0]  icnt;

  // table write port (PCLK): APB writes or the default loader
  wire       ap_we  = apb_wr && (widx == 6'd4) && !busy;
  wire       we_any = busy | ap_we;
  wire [7:0] wa     = busy ? icnt : r_index;
  wire [7:0] wd     = busy ? gamma_def(icnt) : PWDATA[7:0];
  wire       we_r   = busy | (ap_we && (r_sel == 2'd0 || r_sel == 2'd3));
  wire       we_g   = busy | (ap_we && (r_sel == 2'd1 || r_sel == 2'd3));
  wire       we_b   = busy | (ap_we && (r_sel == 2'd2 || r_sel == 2'd3));

  always @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      r_enable <= 1'b1; r_sel <= 2'd3; r_index <= 8'd0; busy <= 1'b1; icnt <= 8'd0;
    end else begin
      if (busy) begin
        icnt <= icnt + 8'd1;
        if (icnt == 8'd255) busy <= 1'b0;
      end
      if (apb_wr) begin
        case (widx)
          6'd1: r_enable <= PWDATA[0];
          6'd2: r_sel    <= PWDATA[1:0];
          6'd3: r_index  <= PWDATA[7:0];
          6'd4: if (!busy) r_index <= r_index + 8'd1;
          6'd5: if (PWDATA[0]) begin busy <= 1'b1; icnt <= 8'd0; end
          default: ;
        endcase
      end
    end
  end

  // ------------------------------------------------------------ the tables
  reg [7:0] lut_r0 [0:255], lut_r1 [0:255];
  reg [7:0] lut_g0 [0:255], lut_g1 [0:255];
  reg [7:0] lut_b0 [0:255], lut_b1 [0:255];
  reg [7:0] rb_r, rb_g, rb_b;                       // APB read-back (copy 0)

  always @(posedge PCLK) begin
    if (we_r) begin lut_r0[wa] <= wd; lut_r1[wa] <= wd; end
    if (we_g) begin lut_g0[wa] <= wd; lut_g1[wa] <= wd; end
    if (we_b) begin lut_b0[wa] <= wd; lut_b1[wa] <= wd; end
    rb_r <= lut_r0[r_index]; rb_g <= lut_g0[r_index]; rb_b <= lut_b0[r_index];
  end

  // ------------------------------------------------ control -> pixel domain
  reg e1, e2, e3, en_ok;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin e1 <= 1'b0; e2 <= 1'b0; e3 <= 1'b0; en_ok <= 1'b0; end
    else begin
      e1 <= r_enable & ~busy; e2 <= e1; e3 <= e2;
      if (e2 == e3) en_ok <= e2;
    end
  end

  // --------------------------------------------------------------- pipeline
  reg [7:0]  q [0:5];
  reg [47:0] d1, res;
  reg        en1;
  always @(posedge pix_clk) begin
    q[0] <= lut_r0[s_axis_tdata[7:0]];
    q[1] <= lut_g0[s_axis_tdata[15:8]];
    q[2] <= lut_b0[s_axis_tdata[23:16]];
    q[3] <= lut_r1[s_axis_tdata[31:24]];
    q[4] <= lut_g1[s_axis_tdata[39:32]];
    q[5] <= lut_b1[s_axis_tdata[47:40]];
    d1   <= s_axis_tdata;
    en1  <= en_ok;
    res  <= en1 ? {q[5], q[4], q[3], q[2], q[1], q[0]} : d1;
  end

  reg        v1, v2, l1, l2;
  reg [2:0]  u1, u2;
  reg [6:0]  k1, k2, t1, t2;
  always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n) begin
      v1 <= 0; v2 <= 0; l1 <= 0; l2 <= 0; u1 <= 0; u2 <= 0; k1 <= 0; k2 <= 0; t1 <= 0; t2 <= 0;
    end else begin
      v1 <= s_axis_tvalid; l1 <= s_axis_tlast; u1 <= s_axis_tuser; k1 <= s_axis_tkeep; t1 <= s_axis_tstrobe;
      v2 <= v1; l2 <= l1; u2 <= u1; k2 <= k1; t2 <= t1;
    end
  end

  assign m_axis_tvalid  = v2;
  assign m_axis_tdata   = res;
  assign m_axis_tlast   = l2;
  assign m_axis_tuser   = u2;
  assign m_axis_tkeep   = k2;
  assign m_axis_tstrobe = t2;

  // ------------------------------------------------------------- read mux
  always @* begin
    PRDATA = 32'd0;
    if (apb_rd) begin
      case (widx)
        6'd0: PRDATA = VERSION;
        6'd1: PRDATA = {23'd0, busy, 7'd0, r_enable};
        6'd2: PRDATA = {30'd0, r_sel};
        6'd3: PRDATA = {24'd0, r_index};
        6'd4: PRDATA = {24'd0, (r_sel == 2'd1) ? rb_g : (r_sel == 2'd2) ? rb_b : rb_r};
        default: PRDATA = 32'd0;
      endcase
    end
  end

endmodule
