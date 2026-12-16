`timescale 1ns/1ps
// Self-checking testbench for isp_gamma_apb: default sRGB table after reset,
// table write / read-back per colour and for all, restore, bypass, sideband.
module tb_top;
  reg PCLK = 0, pix_clk = 0, PRESETn = 0, pix_rst_n = 0;
  always #6.5 PCLK = ~PCLK;
  always #7.0 pix_clk = ~pix_clk;
  reg PSEL = 0, PENABLE = 0, PWRITE = 0; reg [7:0] PADDR = 0; reg [31:0] PWDATA = 0;
  wire [31:0] PRDATA; wire PREADY, PSLVERR;
  reg s_v = 0; reg [47:0] s_d = 0; reg s_l = 0; reg [2:0] s_u = 0;
  wire m_v, m_l; wire [47:0] m_d; wire [2:0] m_u; wire [6:0] m_k, m_s;

  isp_gamma_apb dut(.PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
    .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR),
    .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
    .s_axis_tvalid(s_v), .s_axis_tdata(s_d), .s_axis_tlast(s_l), .s_axis_tuser(s_u),
    .s_axis_tkeep(7'h3F), .s_axis_tstrobe(7'h3F), .s_axis_tready(),
    .m_axis_tvalid(m_v), .m_axis_tdata(m_d), .m_axis_tlast(m_l), .m_axis_tuser(m_u),
    .m_axis_tkeep(m_k), .m_axis_tstrobe(m_s));

  integer errors = 0, checked = 0;
  integer enable = 1;
  integer lut [0:2][0:255];                 // model tables

  function integer srgb(input integer i);
    real x, y;
    begin
      x = i / 255.0;
      if (x <= 0.0031308) y = 12.92 * x; else y = 1.055 * (x ** (1.0/2.4)) - 0.055;
      srgb = $rtoi(y * 255.0 + 0.5); if (srgb > 255) srgb = 255;
    end
  endfunction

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

  reg [47:0] exp_d [0:8191]; reg [2:0] exp_u [0:8191]; reg exp_l [0:8191];
  integer wp = 0, rp = 0;

  function [7:0] mdl(input integer c, input integer v);
    mdl = enable ? lut[c][v] : v;
  endfunction

  task send_frame(input integer npairs, input integer nlines);
    integer ln, i, j; integer v [0:5]; reg [2:0] u; reg [47:0] e;
    begin
      for (ln = 0; ln < nlines; ln = ln + 1) begin
        for (i = 0; i < npairs; i = i + 1) begin
          for (j = 0; j < 6; j = j + 1) v[j] = $urandom_range(0, 255);
          if (ln == 0 && i == 0) begin v[0] = 0; v[1] = 255; end
          u = {(ln == nlines-1 && i == npairs-1), 1'b1, (ln == 0 && i == 0)};
          @(posedge pix_clk); s_v <= 1; s_l <= 0; s_u <= u;
          s_d <= {v[5][7:0], v[4][7:0], v[3][7:0], v[2][7:0], v[1][7:0], v[0][7:0]};
          e = {mdl(2,v[5]), mdl(1,v[4]), mdl(0,v[3]), mdl(2,v[2]), mdl(1,v[1]), mdl(0,v[0])};
          exp_d[wp] = e; exp_u[wp] = u; exp_l[wp] = 0; wp = wp + 1;
          if ($urandom_range(0,5) == 0) begin @(posedge pix_clk); s_v <= 0; end
        end
        @(posedge pix_clk); s_v <= 1; s_d <= 48'hDEAD; s_l <= 1; s_u <= 0;
        exp_d[wp] = 0; exp_u[wp] = 0; exp_l[wp] = 1; wp = wp + 1;
      end
      @(posedge pix_clk); s_v <= 0; s_l <= 0; s_u <= 0;
      repeat (50) @(posedge pix_clk);
    end
  endtask

  always @(posedge pix_clk) if (m_v) begin
    if (rp >= wp) begin errors = errors + 1; $display("ERR unexpected output beat"); end
    else begin
      if (m_u !== exp_u[rp] || m_l !== exp_l[rp] || m_k !== 7'h3F || m_s !== 7'h3F) begin
        errors = errors + 1; $display("ERR sideband beat %0d", rp);
      end
      if (!exp_l[rp] && m_d !== exp_d[rp]) begin
        errors = errors + 1; if (errors < 10) $display("ERR data beat %0d got %h exp %h", rp, m_d, exp_d[rp]);
      end
      checked = checked + 1; rp = rp + 1;
    end
  end

  reg [31:0] rd;
  integer c, i;
  task wait_ready;
    begin
      rd = 32'h100;
      while (rd[8]) apb_r(8'h04, rd);
      repeat (10) @(posedge pix_clk);
    end
  endtask
  task check_readback(input integer ch, input integer idx);
    begin
      apb_w(8'h08, ch); apb_w(8'h0C, idx); apb_r(8'h10, rd);
      if (rd !== lut[ch][idx]) begin errors = errors + 1; $display("ERR readback ch %0d [%0d] = %0d exp %0d", ch, idx, rd, lut[ch][idx]); end
    end
  endtask

  initial begin
    for (c = 0; c < 3; c = c + 1) for (i = 0; i < 256; i = i + 1) lut[c][i] = srgb(i);
    repeat (5) @(posedge PCLK); PRESETn = 1; pix_rst_n = 1;
    apb_r(8'h00, rd); if (rd !== 32'h0005_0000) begin errors = errors + 1; $display("ERR VERSION %h", rd); end
    wait_ready;
    apb_r(8'h04, rd); if (rd !== 1) begin errors = errors + 1; $display("ERR CTRL after init %h", rd); end
    // 1: default sRGB tables applied without any software setup
    send_frame(8, 4);
    check_readback(0, 0); check_readback(1, 64); check_readback(2, 200);
    // 2: write a ramp into G only (inverted), and a constant into all at entries 10..12
    apb_w(8'h08, 1); apb_w(8'h0C, 0);
    for (i = 0; i < 256; i = i + 1) begin apb_w(8'h10, 255 - i); lut[1][i] = 255 - i; end
    apb_w(8'h08, 3); apb_w(8'h0C, 10);
    for (i = 10; i < 13; i = i + 1) begin apb_w(8'h10, 77); for (c = 0; c < 3; c = c + 1) lut[c][i] = 77; end
    repeat (10) @(posedge pix_clk);
    send_frame(16, 4);
    check_readback(1, 5); check_readback(0, 11); check_readback(2, 12); check_readback(1, 11);
    // 3: bypass
    enable = 0; apb_w(8'h04, 0); repeat (10) @(posedge pix_clk);
    send_frame(8, 3);
    // 4: restore sRGB and enable again
    apb_w(8'h04, 1); apb_w(8'h14, 1); enable = 1;
    for (c = 0; c < 3; c = c + 1) for (i = 0; i < 256; i = i + 1) lut[c][i] = srgb(i);
    wait_ready;
    send_frame(8, 3);
    check_readback(1, 5);
    repeat (10) @(posedge pix_clk);
    if (rp != wp) begin errors = errors + 1; $display("ERR beats expected %0d got %0d", wp, rp); end
    if (errors == 0) $display("SCOREBOARD PASS: %0d beats, default sRGB, table writes, read-back, bypass, restore", checked);
    else $display("SCOREBOARD FAIL: %0d errors", errors);
    $finish;
  end
endmodule
