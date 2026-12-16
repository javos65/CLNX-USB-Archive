`timescale 1ns/1ps
// Self-checking testbench for isp_rawfe_apb: reference model of black level,
// gains (manual and grey-world auto), RAW10 -> RAW8 rounding, statistics, bypass.
module tb_top;
  reg PCLK = 0, pix_clk = 0, PRESETn = 0, pix_rst_n = 0;
  always #6.5 PCLK = ~PCLK;
  always #7.0 pix_clk = ~pix_clk;
  reg PSEL = 0, PENABLE = 0, PWRITE = 0; reg [7:0] PADDR = 0; reg [31:0] PWDATA = 0;
  wire [31:0] PRDATA; wire PREADY, PSLVERR;
  reg s_v = 0; reg [19:0] s_d = 0; reg s_l = 0; reg [2:0] s_u = 0;
  wire m_v, m_l; wire [15:0] m_d; wire [2:0] m_u;

  isp_rawfe_apb dut(.PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
    .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR),
    .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
    .s_axis_tvalid(s_v), .s_axis_tdata(s_d), .s_axis_tlast(s_l), .s_axis_tuser(s_u), .s_axis_tready(),
    .m_axis_tvalid(m_v), .m_axis_tdata(m_d), .m_axis_tlast(m_l), .m_axis_tuser(m_u));

  integer errors = 0, checked = 0;
  // model state (mirrors the registers)
  integer enable = 1, autom = 1, pattern = 2, black = 64, dgain = 256;
  integer man_r = 1024, man_g = 1024, man_b = 1024;
  integer auto_r = 1024, auto_b = 1024;
  integer nframes = 0;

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

  function integer clampq(input longint num, input longint den);
    longint q;
    begin
      if (den == 0) clampq = 1024;
      else begin
        q = num / den;
        if (q > 4095) clampq = 4095; else if (q < 256) clampq = 256; else clampq = q;
      end
    end
  endfunction

  function integer colour(input integer r, input integer c, input integer p);
    integer pr, pc;
    begin
      pr = (p >> 1) & 1; pc = p & 1;
      if (r == pr && c == pc) colour = 0;
      else if (r != pr && c != pc) colour = 2;
      else colour = 1;
    end
  endfunction

  integer gw [0:2];       // white balance gains used in the current frame
  function [7:0] model(input integer raw, input integer col);
    integer v, cg, t, o;
    begin
      if (!enable) t = raw;
      else begin
        v  = (raw > black) ? raw - black : 0;
        cg = (gw[col] * dgain) >> 8;
        t  = (v * cg + 512) >> 10;
        if (t > 1023) t = 1023;
      end
      o = (t + 2) >> 2; if (o > 255) o = 255;
      model = o;
    end
  endfunction

  reg [15:0] exp_d [0:8191]; reg [2:0] exp_u [0:8191]; reg exp_l [0:8191];
  integer wp = 0, rp = 0;
  longint sum [0:2]; integer npix;

  task send_frame(input integer npairs, input integer nlines);
    integer ln, i, r0, r1, c0, c1, v0, v1; reg [2:0] u;
    begin
      sum[0] = 0; sum[1] = 0; sum[2] = 0; npix = 0;
      gw[0] = autom ? auto_r : man_r; gw[1] = autom ? 1024 : man_g; gw[2] = autom ? auto_b : man_b;
      for (ln = 0; ln < nlines; ln = ln + 1) begin
        for (i = 0; i < npairs; i = i + 1) begin
          c0 = colour(ln & 1, 0, pattern); c1 = colour(ln & 1, 1, pattern);
          // colour dependent levels so that auto white balance has something to do
          r0 = $urandom_range(0, (c0 == 0) ? 500 : (c0 == 1) ? 900 : 350);
          r1 = $urandom_range(0, (c1 == 0) ? 500 : (c1 == 1) ? 900 : 350);
          if (ln == 0 && i == 0) begin r0 = 1023; r1 = 10; end      // saturation / below black
          u = {(ln == nlines-1 && i == npairs-1), 1'b1, (ln == 0 && i == 0)};
          @(posedge pix_clk); s_v <= 1; s_d <= {r1[9:0], r0[9:0]}; s_l <= 0; s_u <= u;
          exp_d[wp] = {model(r1, c1), model(r0, c0)}; exp_u[wp] = u; exp_l[wp] = 0; wp = wp + 1;
          v0 = (r0 > black) ? r0 - black : 0; v1 = (r1 > black) ? r1 - black : 0;
          sum[c0] = sum[c0] + v0; sum[c1] = sum[c1] + v1; npix = npix + 2;
          if ($urandom_range(0,5) == 0) begin @(posedge pix_clk); s_v <= 0; end
        end
        @(posedge pix_clk); s_v <= 1; s_d <= 20'hDEAD; s_l <= 1; s_u <= 0;     // end of line beat
        exp_d[wp] = 0; exp_u[wp] = 0; exp_l[wp] = 1; wp = wp + 1;
      end
      @(posedge pix_clk); s_v <= 0; s_l <= 0; s_u <= 0;
      auto_r = clampq(sum[1]*512, sum[0]); auto_b = clampq(sum[1]*512, sum[2]);
      nframes = nframes + 1;
      repeat (300) @(posedge pix_clk);
    end
  endtask

  always @(posedge pix_clk) if (m_v) begin
    if (rp >= wp) begin errors = errors + 1; $display("ERR unexpected output beat"); end
    else begin
      if (m_u !== exp_u[rp] || m_l !== exp_l[rp]) begin
        errors = errors + 1; $display("ERR sideband beat %0d", rp);
      end
      if (!exp_l[rp] && m_d !== exp_d[rp]) begin
        errors = errors + 1; if (errors < 10) $display("ERR data beat %0d got %h exp %h", rp, m_d, exp_d[rp]);
      end
      checked = checked + 1; rp = rp + 1;
    end
  end

  reg [31:0] rd;
  task check_stats;
    begin
      apb_r(8'h20, rd); if (rd[15:0] !== nframes) begin errors = errors + 1; $display("ERR frames %0d exp %0d", rd, nframes); end
      apb_r(8'h24, rd); if (rd !== sum[0]) begin errors = errors + 1; $display("ERR SUM_R %0d exp %0d", rd, sum[0]); end
      apb_r(8'h28, rd); if (rd !== sum[1]) begin errors = errors + 1; $display("ERR SUM_G %0d exp %0d", rd, sum[1]); end
      apb_r(8'h2C, rd); if (rd !== sum[2]) begin errors = errors + 1; $display("ERR SUM_B %0d exp %0d", rd, sum[2]); end
      apb_r(8'h30, rd); if (rd !== npix) begin errors = errors + 1; $display("ERR PIXCNT %0d exp %0d", rd, npix); end
      apb_r(8'h34, rd); if (rd !== gw[0]) begin errors = errors + 1; $display("ERR CUR_R %0d exp %0d", rd, gw[0]); end
      apb_r(8'h38, rd); if (rd !== gw[1]) begin errors = errors + 1; $display("ERR CUR_G %0d exp %0d", rd, gw[1]); end
      apb_r(8'h3C, rd); if (rd !== gw[2]) begin errors = errors + 1; $display("ERR CUR_B %0d exp %0d", rd, gw[2]); end
    end
  endtask

  task check_reg(input [7:0] a, input [31:0] e);
    begin apb_r(a, rd); if (rd !== e) begin errors = errors + 1; $display("ERR reg %h = %h exp %h", a, rd, e); end end
  endtask

  initial begin
    repeat (5) @(posedge PCLK); PRESETn = 1; pix_rst_n = 1; repeat (5) @(posedge pix_clk);
    // reset values: the block works without any software setup
    check_reg(8'h00, 32'h0004_0000); check_reg(8'h04, 3); check_reg(8'h08, 2);
    check_reg(8'h0C, 64); check_reg(8'h10, 256);
    check_reg(8'h14, 1024); check_reg(8'h18, 1024); check_reg(8'h1C, 1024);
    // frames 1-2: defaults, auto white balance converging
    send_frame(8, 6); check_stats;
    send_frame(8, 6); check_stats;
    $display("auto gains after frame 2: R %0d B %0d", auto_r, auto_b);
    // frame 3: manual gains, digital gain 2.5, other black level and pattern
    autom = 0; man_r = 2000; man_g = 900; man_b = 1500; dgain = 640; black = 40; pattern = 3;
    apb_w(8'h04, 1); apb_w(8'h14, man_r); apb_w(8'h18, man_g); apb_w(8'h1C, man_b);
    apb_w(8'h10, dgain); apb_w(8'h0C, black); apb_w(8'h08, pattern); repeat (10) @(posedge pix_clk);
    send_frame(8, 6); check_stats;
    // frame 4: back to auto, pattern RGGB
    autom = 1; pattern = 0; apb_w(8'h04, 3); apb_w(8'h08, 0); repeat (10) @(posedge pix_clk);
    send_frame(8, 6); check_stats;
    // frame 5: bypass
    enable = 0; apb_w(8'h04, 2); repeat (10) @(posedge pix_clk);
    send_frame(8, 6);
    repeat (10) @(posedge pix_clk);
    if (rp != wp) begin errors = errors + 1; $display("ERR beats expected %0d got %0d", wp, rp); end
    if (errors == 0) $display("SCOREBOARD PASS: %0d beats, 5 frames, black level, gains, statistics and auto WB match", checked);
    else $display("SCOREBOARD FAIL: %0d errors", errors);
    $finish;
  end
endmodule
