`timescale 1ns/1ps
module tb_top;
  reg PCLK = 0, pix_clk = 0, PRESETn = 0, pix_rst_n = 0;
  always #6.5 PCLK = ~PCLK;
  always #7.0 pix_clk = ~pix_clk;
  reg PSEL = 0, PENABLE = 0, PWRITE = 0; reg [7:0] PADDR = 0; reg [31:0] PWDATA = 0;
  wire [31:0] PRDATA; wire PREADY, PSLVERR;
  reg s_v = 0; reg [47:0] s_d = 0; reg s_l = 0; reg [2:0] s_u = 0;
  wire m_v, m_l; wire [47:0] m_d; wire [2:0] m_u; wire [6:0] m_k, m_s;

  isp_ccm_apb dut(.PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE),
    .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR),
    .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
    .s_axis_tvalid(s_v), .s_axis_tdata(s_d), .s_axis_tlast(s_l), .s_axis_tuser(s_u),
    .s_axis_tkeep(7'h3F), .s_axis_tstrobe(7'h3F), .s_axis_tready(),
    .m_axis_tvalid(m_v), .m_axis_tdata(m_d), .m_axis_tlast(m_l), .m_axis_tuser(m_u),
    .m_axis_tkeep(m_k), .m_axis_tstrobe(m_s));

  integer errors = 0, checked = 0;
  integer mc [0:8]; integer oc [0:2]; integer en;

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

  task setcfg(input integer e);
    integer i;
    begin
      en = e;
      apb_w(8'h04, e);
      for (i = 0; i < 9; i = i + 1) apb_w(8'h08 + 4*i, mc[i] & 32'h1FFF);
      for (i = 0; i < 3; i = i + 1) apb_w(8'h2C + 4*i, oc[i] & 32'h1FF);
    end
  endtask

  function [7:0] model(input integer r, input integer g, input integer b, input integer row);
    integer s, f;
    begin
      s = mc[3*row]*r + mc[3*row+1]*g + mc[3*row+2]*b + 512;
      f = (s >>> 10) + oc[row];
      if (!en) model = (row == 0) ? r : (row == 1) ? g : b;
      else if (f < 0) model = 0; else if (f > 255) model = 255; else model = f;
    end
  endfunction

  // expected queue
  reg [47:0] exp_d [0:4095]; reg [2:0] exp_u [0:4095]; reg exp_l [0:4095];
  integer wp = 0, rp = 0;

  task send_frame(input integer npairs, input integer nlines);
    integer ln, i, q, ch; reg [47:0] d; integer v [0:5];
    begin
      for (ln = 0; ln < nlines; ln = ln + 1) begin
        for (i = 0; i < npairs; i = i + 1) begin
          for (q = 0; q < 6; q = q + 1) v[q] = $urandom_range(0, 255);
          d = {v[5][7:0], v[4][7:0], v[3][7:0], v[2][7:0], v[1][7:0], v[0][7:0]};
          // order: [7:0]=R0 [15:8]=G0 [23:16]=B0 [31:24]=R1 ...
          @(posedge pix_clk); s_v <= 1; s_d <= d; s_l <= 0;
          s_u <= {(ln == nlines-1 && i == npairs-1), 1'b1, (ln == 0 && i == 0)};
          exp_d[wp] = {model(v[3],v[4],v[5],2), model(v[3],v[4],v[5],1), model(v[3],v[4],v[5],0),
                       model(v[0],v[1],v[2],2), model(v[0],v[1],v[2],1), model(v[0],v[1],v[2],0)};
          exp_u[wp] = {(ln == nlines-1 && i == npairs-1), 1'b1, (ln == 0 && i == 0)};
          exp_l[wp] = 0; wp = wp + 1;
          if ($urandom_range(0,5) == 0) begin @(posedge pix_clk); s_v <= 0; end
        end
        @(posedge pix_clk); s_v <= 1; s_d <= 48'hDEAD; s_l <= 1; s_u <= 0;
        exp_d[wp] = 48'd0; exp_u[wp] = 0; exp_l[wp] = 1; wp = wp + 1;
      end
      @(posedge pix_clk); s_v <= 0; s_l <= 0; s_u <= 0;
      repeat (8) @(posedge pix_clk);
    end
  endtask

  // checker
  always @(posedge pix_clk) if (m_v) begin
    if (rp >= wp) begin errors = errors + 1; $display("ERR: unexpected output beat"); end
    else begin
      if (m_u !== exp_u[rp] || m_l !== exp_l[rp] || m_k !== 7'h3F || m_s !== 7'h3F) begin
        errors = errors + 1; $display("ERR sideband beat %0d u=%b/%b l=%b/%b", rp, m_u, exp_u[rp], m_l, exp_l[rp]);
      end
      if (!exp_l[rp] && m_d !== exp_d[rp]) begin
        errors = errors + 1; if (errors < 10) $display("ERR data beat %0d got %h exp %h", rp, m_d, exp_d[rp]);
      end
      checked = checked + 1; rp = rp + 1;
    end
  end

  reg [31:0] rd; integer i;
  initial begin
    repeat (5) @(posedge PCLK); PRESETn = 1; pix_rst_n = 1; repeat (5) @(posedge pix_clk);
    apb_r(8'h00, rd); if (rd !== 32'h0002_0000) begin errors = errors + 1; $display("ERR VERSION %h", rd); end
    // frame 1: reset default = identity
    for (i = 0; i < 9; i = i + 1) mc[i] = (i % 4 == 0) ? 1024 : 0;
    for (i = 0; i < 3; i = i + 1) oc[i] = 0;
    en = 1;
    send_frame(8, 6);
    // frame 2: typical CCM with negative terms and offsets
    mc[0]=1500; mc[1]=-300; mc[2]=-176; mc[3]=-200; mc[4]=1400; mc[5]=-176; mc[6]=-100; mc[7]=-324; mc[8]=1448;
    oc[0]=10; oc[1]=-5; oc[2]=3;
    setcfg(1); repeat (10) @(posedge pix_clk);
    send_frame(8, 6);
    // frame 3: extreme coefficients, saturate
    mc[0]=4095; mc[1]=-4096; mc[2]=2000; mc[3]=-4096; mc[4]=4095; mc[5]=-2000; mc[6]=3000; mc[7]=3000; mc[8]=-4096;
    oc[0]=255; oc[1]=-256; oc[2]=0;
    setcfg(1); repeat (10) @(posedge pix_clk);
    send_frame(8, 6);
    // frame 4: bypass
    setcfg(0); repeat (10) @(posedge pix_clk);
    send_frame(8, 6);
    apb_r(8'h08, rd);
    if (rd !== 32'h0000_0FFF && rd !== 32'h0000_1FFF) $display("note M00 readback %h", rd);
    repeat (10) @(posedge pix_clk);
    if (rp != wp) begin errors = errors + 1; $display("ERR beats expected %0d got %0d", wp, rp); end
    if (errors == 0) $display("SCOREBOARD PASS: %0d beats, 4 frames match", checked);
    else $display("SCOREBOARD FAIL: %0d errors", errors);
    $finish;
  end
endmodule
