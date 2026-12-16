`timescale 1ns/1ps
// Self-checking testbench: isp_csc_apb -> yuv422_axis_to_fifo64.
// Checks: register reset values and read-back, BT.601 limited conversion of
// random frames (model in the testbench), chroma average and pixel0/pixel1
// modes, SWAP_UV, grey output when disabled, new settings only at the next frame,
// 64-bit packing order, frame_valid around the data, words per frame.
module tb_top;
  reg PCLK = 0, pix_clk = 0, PRESETn = 0, pix_rst_n = 0;
  always #6.5 PCLK = ~PCLK;
  always #7.0 pix_clk = ~pix_clk;
  reg PSEL = 0, PENABLE = 0, PWRITE = 0; reg [7:0] PADDR = 0; reg [31:0] PWDATA = 0;
  wire [31:0] PRDATA; wire PREADY, PSLVERR;
  reg s_v = 0; reg [47:0] s_d = 0; reg s_l = 0; reg [2:0] s_u = 0;
  wire c_v, c_l; wire [31:0] c_d; wire [2:0] c_u; wire [6:0] c_k, c_s;
  wire [63:0] y_d; wire y_v, y_lv, y_fv;

  isp_csc_apb dut(.PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
    .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR),
    .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
    .s_axis_tvalid(s_v), .s_axis_tdata(s_d), .s_axis_tlast(s_l), .s_axis_tuser(s_u),
    .s_axis_tkeep(7'h3F), .s_axis_tstrobe(7'h3F), .s_axis_tready(),
    .m_axis_tvalid(c_v), .m_axis_tdata(c_d), .m_axis_tlast(c_l), .m_axis_tuser(c_u),
    .m_axis_tkeep(c_k), .m_axis_tstrobe(c_s));

  yuv422_axis_to_fifo64 br(.clk(pix_clk), .reset_n(pix_rst_n),
    .s_axis_tvalid(c_v), .s_axis_tdata(c_d), .s_axis_tlast(c_l), .s_axis_tuser(c_u), .s_axis_tready(),
    .yuv_data_o(y_d), .yuv_data_valid_o(y_v), .line_valid_o(y_lv), .frame_valid_o(y_fv));

  integer errors = 0, checked = 0;

  // model settings (what the pixel domain should use for the frame being sent)
  integer mc [0:8]; integer moff [0:2]; integer men = 1, mavg = 1, mswap = 0;

  task apb_w(input [7:0] a, input [31:0] d);
    begin
      @(posedge PCLK); PSEL <= 1; PWRITE <= 1; PADDR <= a; PWDATA <= d; PENABLE <= 0;
      @(posedge PCLK); PENABLE <= 1;
      @(posedge PCLK); PSEL <= 0; PENABLE <= 0; PWRITE <= 0;
    end
  endtask
  task apb_r(input [7:0] a, output [31:0] d);
    begin
      @(posedge PCLK); PSEL <= 1; PWRITE <= 0; PADDR <= a; PENABLE <= 0;
      @(posedge PCLK); PENABLE <= 1;
      @(negedge PCLK); d = PRDATA;
      @(posedge PCLK); PSEL <= 0; PENABLE <= 0;
    end
  endtask
  task chk(input [255:0] what, input integer got, input integer exp);
    begin
      checked = checked + 1;
      if (got !== exp) begin
        errors = errors + 1;
        if (errors < 20) $display("ERROR %0s: got %0d (0x%0h) expected %0d (0x%0h)", what, got, got, exp, exp);
      end
    end
  endtask

  function integer cl(input integer v);
    cl = (v < 0) ? 0 : (v > 255) ? 255 : v;
  endfunction
  function integer conv(input integer row, input integer r, input integer g, input integer b);
    integer s;
    begin
      s = mc[3*row]*r + mc[3*row+1]*g + mc[3*row+2]*b + 512;
      conv = cl((s >>> 10) + moff[row]);
    end
  endfunction

  // expected 32-bit beats, then packed to 64-bit words
  reg [31:0] exp_b [0:16383]; integer wp = 0, rp = 0;

  task push_pair(input [7:0] r0, g0, b0, r1, g1, b1);
    integer y0, y1, u, v, ur, ug, ub, vr, vg, vb;
    begin
      if (!men) begin
        exp_b[wp] = {8'd128, g1, 8'd128, g0};
      end else begin
        if (mavg) begin
          ur = (r0 + r1 + 1) / 2; ug = (g0 + g1 + 1) / 2; ub = (b0 + b1 + 1) / 2;
          vr = ur; vg = ug; vb = ub;
        end else begin
          ur = r0; ug = g0; ub = b0; vr = r1; vg = g1; vb = b1;
        end
        y0 = conv(0, r0, g0, b0); y1 = conv(0, r1, g1, b1);
        u  = conv(1, ur, ug, ub); v  = conv(2, vr, vg, vb);
        if (mswap) exp_b[wp] = {u[7:0], y1[7:0], v[7:0], y0[7:0]};
        else       exp_b[wp] = {v[7:0], y1[7:0], u[7:0], y0[7:0]};
      end
      wp = wp + 1;
    end
  endtask

  // frame: tuser like b2p_axis: [0] SOF on the first beat, [1] active, [2] EOF on the last line
  task send_frame(input integer npairs, input integer nlines);
    integer ln, i; reg [7:0] p [0:5];
    begin
      for (ln = 0; ln < nlines; ln = ln + 1) begin
        for (i = 0; i < npairs; i = i + 1) begin
          p[0] = $random; p[1] = $random; p[2] = $random; p[3] = $random; p[4] = $random; p[5] = $random;
          if (ln == 0 && i == 0) begin p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 255; p[4] = 255; p[5] = 255; end
          @(posedge pix_clk);
          s_v <= 1; s_d <= {p[5], p[4], p[3], p[2], p[1], p[0]};
          s_u <= {(ln == nlines - 1), 1'b1, (ln == 0 && i == 0)};
          s_l <= (i == npairs - 1);
          push_pair(p[0], p[1], p[2], p[3], p[4], p[5]);
          if ($random % 4 == 0) begin @(posedge pix_clk); s_v <= 0; s_l <= 0; s_u <= 0; end // gaps
        end
        @(posedge pix_clk); s_v <= 0; s_l <= 0; s_u <= 0;
        repeat (6) @(posedge pix_clk);            // horizontal blanking
      end
      repeat (40) @(posedge pix_clk);             // vertical blanking
    end
  endtask

  // checker on the 64-bit side
  integer words = 0, frames_seen = 0; reg fv_d = 0;
  always @(posedge pix_clk) begin
    fv_d <= y_fv;
    if (y_fv & !fv_d) frames_seen = frames_seen + 1;
    if (y_v) begin
      if (!y_fv) begin errors = errors + 1; $display("ERROR data word outside frame_valid"); end
      if (!fv_d) begin errors = errors + 1; $display("ERROR data word on the frame_valid rising clock"); end
      chk("word low ", y_d[31:0],  exp_b[rp]);
      chk("word high", y_d[63:32], exp_b[rp + 1]);
      rp = rp + 2; words = words + 1;
    end
  end

  integer k; reg [31:0] d;
  initial begin
    mc[0] = 263; mc[1] = 516; mc[2] = 100; mc[3] = -152; mc[4] = -298; mc[5] = 450;
    mc[6] = 450; mc[7] = -377; mc[8] = -73; moff[0] = 16; moff[1] = 128; moff[2] = 128;
    repeat (5) @(posedge PCLK); PRESETn = 1; pix_rst_n = 1;

    // registers
    apb_r(8'h00, d); chk("VERSION", d, 32'h0006_0000);
    apb_r(8'h04, d); chk("CTRL reset", d, 3);
    for (k = 0; k < 9; k = k + 1) begin apb_r(8'h08 + 4*k, d); chk("coef reset", $signed(d), mc[k]); end
    for (k = 0; k < 3; k = k + 1) begin apb_r(8'h2C + 4*k, d); chk("off reset", $signed(d), moff[k]); end
    apb_w(8'h14, 32'hFFFFF800); apb_r(8'h14, d); chk("coef rw neg", $signed(d), -2048);
    apb_w(8'h14, -152 & 32'hFFF);                       // restore CU0

    // 1: default BT.601 limited, chroma average
    send_frame(16, 4);
    // 2: BT.601 full + pixel0/pixel1 chroma + swap; set during blanking, used from next frame
    mc[0] = 306; mc[1] = 601; mc[2] = 117; mc[3] = -173; mc[4] = -339; mc[5] = 512;
    mc[6] = 512; mc[7] = -429; mc[8] = -83; moff[0] = 0;
    for (k = 0; k < 9; k = k + 1) apb_w(8'h08 + 4*k, mc[k] & 32'hFFF);
    apb_w(8'h2C, 0);
    apb_w(8'h04, 32'h5); mavg = 0; mswap = 1;
    send_frame(16, 4);
    // 3: disabled -> grey
    apb_w(8'h04, 32'h0); men = 0;
    send_frame(8, 2);
    // 4: a write during a frame must not apply until the next frame
    apb_w(8'h04, 32'h3); men = 1; mavg = 1; mswap = 0;
    fork
      send_frame(16, 6);
      begin repeat (60) @(posedge pix_clk); apb_w(8'h08, 32'd0); end
    join
    mc[0] = 0;
    send_frame(16, 2);

    repeat (50) @(posedge pix_clk);
    apb_r(8'h38, d); chk("FRAMES", d, 5);
    chk("frames on frame_valid", frames_seen, 5);
    chk("all beats checked", rp, wp);
    chk("frame_valid low at end", y_fv, 0);
    $display("checks %0d, words %0d, errors %0d", checked, words, errors);
    if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED");
    $finish;
  end
endmodule
