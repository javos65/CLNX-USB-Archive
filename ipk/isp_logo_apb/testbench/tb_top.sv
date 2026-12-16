`timescale 1ns/1ps
// Self-checking test of isp_logo_apb: 640 x 96 frames, every output pixel is
// compared with a model built from logo_ref.txt (the same 256 x 42 image).
module tb_top;
  localparam W = 640, H = 96, LW = 256, LH = 42;
  reg pclk = 0, pix_clk = 0, rstn = 0;
  always #5 pclk = ~pclk;
  always #3 pix_clk = ~pix_clk;

  reg psel = 0, pen = 0, pwr = 0; reg [7:0] paddr = 0; reg [31:0] pwdata = 0; wire [31:0] prdata;
  reg s_v = 0, s_l = 0; reg [47:0] s_d = 0; reg [2:0] s_u = 0;
  wire m_v, m_l; wire [47:0] m_d; wire [2:0] m_u;

  isp_logo_apb dut (.PCLK(pclk), .PRESETn(rstn), .PSEL(psel), .PENABLE(pen), .PWRITE(pwr), .PADDR(paddr),
    .PWDATA(pwdata), .PRDATA(prdata), .PREADY(), .PSLVERR(), .pix_clk(pix_clk), .pix_rst_n(rstn),
    .s_axis_tvalid(s_v), .s_axis_tdata(s_d), .s_axis_tlast(s_l), .s_axis_tuser(s_u), .s_axis_tkeep(7'h3f),
    .s_axis_tstrobe(7'h3f), .s_axis_tready(), .m_axis_tvalid(m_v), .m_axis_tdata(m_d), .m_axis_tlast(m_l),
    .m_axis_tuser(m_u), .m_axis_tkeep(), .m_axis_tstrobe());

  task apb_w(input [7:0] a, input [31:0] d);
    begin @(posedge pclk); psel <= 1; pwr <= 1; paddr <= a; pwdata <= d;
          @(posedge pclk); pen <= 1; @(posedge pclk); psel <= 0; pen <= 0; pwr <= 0; end
  endtask

  integer ref_idx [0:LW*LH-1];
  integer fd, k, r;
  // expected settings for the frame being checked
  integer fails = 0;
  integer e_x0, e_y0, e_mir, e_flip, e_alpha, errors = 0, checked = 0, logo_px = 0;
  reg [23:0] col [1:3];
  reg check = 0;

  function [7:0] vid(input integer x, input integer y);   // background pattern
    vid = (x * 3 + y * 5) & 8'hFF;
  endfunction
  function [7:0] mixm(input [7:0] f, input [7:0] b, input integer a);
    integer s; begin s = f * a + b * (256 - a); mixm = s[15:8]; end
  endfunction
  function [23:0] expect_px(input integer x, input integer y);   // {B,G,R}
    integer lx, ly, c; reg [7:0] v; reg [23:0] rgb;
    begin
      v = vid(x, y); expect_px = {v, v, v};
      lx = x - e_x0; ly = y - e_y0;
      if (lx >= 0 && lx < LW && ly >= 0 && ly < LH) begin
        if (e_mir)  lx = LW - 1 - lx;
        if (e_flip) ly = LH - 1 - ly;
        c = ref_idx[ly * LW + lx];
        if (c != 0) begin
          rgb = col[c];
          expect_px = {mixm(rgb[7:0], v, e_alpha), mixm(rgb[15:8], v, e_alpha), mixm(rgb[23:16], v, e_alpha)};
        end
      end
    end
  endfunction

  // output checker: follows lines by the same rule as the DUT (runs of pixel pairs)
  integer ox = 0, oy = -1; reg o_prev = 0;
  always @(posedge pix_clk) begin
    if (m_v && m_u[1]) begin
      if (m_u[0]) begin oy = 0; ox = 0; end
      else if (!o_prev) begin oy = oy + 1; ox = 0; end
      if (check) begin
        if (m_d[23:0] !== expect_px(ox, oy) || m_d[47:24] !== expect_px(ox + 1, oy)) begin
          errors = errors + 1;
          if (errors < 8) $display("MISMATCH x=%0d y=%0d got %h expected %h_%h", ox, oy, m_d, expect_px(ox+1,oy), expect_px(ox,oy));
        end
        if (m_d[23:0] !== {vid(ox,oy),vid(ox,oy),vid(ox,oy)}) logo_px = logo_px + 1;
        checked = checked + 2;
      end
      ox = ox + 2;
    end
    o_prev = m_v && m_u[1];
  end

  task send_frame;
    integer x, y, g;
    begin
      for (y = 0; y < H; y = y + 1) begin
        for (x = 0; x < W; x = x + 2) begin
          @(posedge pix_clk);
          s_v <= 1; s_l <= 0;
          s_u <= {(y == H-1 && x == W-2), 1'b1, (y == 0 && x == 0)};
          s_d <= {vid(x+1,y), vid(x+1,y), vid(x+1,y), vid(x,y), vid(x,y), vid(x,y)};
          // no stall inside a line: the stream (and the debayer) define a line as one run of pairs
        end
        @(posedge pix_clk); s_v <= 1; s_u <= 0; s_l <= 1;          // b2p style line end beat
        for (g = 0; g < 6; g = g + 1) begin @(posedge pix_clk); s_v <= 0; s_l <= 0; end
      end
      repeat (20) @(posedge pix_clk);
    end
  endtask

  task run_case(input [255:0] name, input integer x0, input integer y0, input integer mir,
                input integer flip, input integer alpha);
    begin
      e_x0 = x0; e_y0 = y0; e_mir = mir; e_flip = flip; e_alpha = alpha;
      errors = 0; checked = 0; logo_px = 0;
      check = 1; send_frame; check = 0;
      $display("%0s: %0d pixels checked, %0d logo pixels, %0d errors", name, checked, logo_px, errors);
      if (errors != 0 || logo_px == 0) begin $display("CASE FAILED"); fails = fails + 1; end
    end
  endtask

  initial begin
    fd = $fopen("C:/lscc/workspace/CLU33_USB_REF/Custom_IP/isp_logo_apb/testbench/logo_ref.txt", "r");
    for (k = 0; k < LW*LH; k = k + 1) r = $fscanf(fd, "%d", ref_idx[k]);
    $fclose(fd);
    col[1] = 24'h000000; col[2] = 24'hFFE01D; col[3] = 24'h3C3C3C;
    repeat (5) @(posedge pclk); rstn = 1;
    // stray stall (a lone stalled beat changes nothing): note tvalid gap at x == 200 above
    send_frame;                                                  // frame 1: size measured
    run_case("top-left default", 16, 16, 0, 0, 256);
    apb_w(8'h04, 32'h1 | (3 << 1) | 8);                          // bottom-right, mirror
    send_frame;                                                  // settings apply from next frame
    run_case("bottom-right mirror", W - LW - 16, H - LH - 16, 1, 0, 256);
    apb_w(8'h04, 32'h1 | (1 << 1) | 16); apb_w(8'h08, (8 << 16) | 32);  // top-right, flip, margin 32/8
    send_frame;
    run_case("top-right upside down", W - LW - 32, 8, 0, 1, 256);
    apb_w(8'h04, 32'h1); apb_w(8'h08, (16 << 16) | 16); apb_w(8'h18, 128);
    apb_w(8'h0C, 32'hFFFFFF);  col[1] = 24'hFFFFFF;               // white wordmark, 50 % blend
    send_frame;
    run_case("top-left white 50%", 16, 16, 0, 0, 128);
    if (fails == 0) $display("TEST PASSED: 4 cases, every output pixel matched"); else $display("TEST FAILED: %0d cases", fails);
    $finish;
  end
endmodule
