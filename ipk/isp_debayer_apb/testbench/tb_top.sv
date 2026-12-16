`timescale 1ns/1ps
// Self-checking testbench for isp_debayer_apb.
// Drives b2p_axis-style frames (dummy cycles, dummy lines, sof/eof in tuser),
// compares every output pixel against a bilinear golden model with edge
// mirroring, checks sof/eof/tlast framing, and exercises the APB registers
// (pattern change between frames, version, frame counter, width).
module tb_top;

  localparam W  = 16;          // pixels per line
  localparam H  = 8;           // lines
  localparam WP = W/2;

  reg PCLK = 0, pix_clk = 0;
  always #5  PCLK    = ~PCLK;
  always #7  pix_clk = ~pix_clk;
  reg PRESETn = 0, pix_rst_n = 0;

  // APB
  reg         PSEL = 0, PENABLE = 0, PWRITE = 0;
  reg  [7:0]  PADDR = 0;
  reg  [31:0] PWDATA = 0;
  wire [31:0] PRDATA;
  wire        PREADY, PSLVERR;

  // stream
  reg         s_tvalid = 0;
  reg  [15:0] s_tdata  = 0;
  reg         s_tlast  = 0;
  reg  [2:0]  s_tuser  = 0;
  wire        s_tready;
  wire        m_tvalid, m_tlast;
  wire [47:0] m_tdata;
  wire [2:0]  m_tuser;
  wire [6:0]  m_tkeep, m_tstrobe;

  isp_debayer_apb #(.AW(4)) dut (
    .PCLK(PCLK), .PRESETn(PRESETn), .PSEL(PSEL), .PENABLE(PENABLE),
    .PWRITE(PWRITE), .PADDR(PADDR), .PWDATA(PWDATA), .PRDATA(PRDATA),
    .PREADY(PREADY), .PSLVERR(PSLVERR),
    .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
    .s_axis_tvalid(s_tvalid), .s_axis_tdata(s_tdata), .s_axis_tlast(s_tlast),
    .s_axis_tuser(s_tuser), .s_axis_tready(s_tready),
    .m_axis_tvalid(m_tvalid), .m_axis_tdata(m_tdata), .m_axis_tlast(m_tlast),
    .m_axis_tuser(m_tuser), .m_axis_tkeep(m_tkeep), .m_axis_tstrobe(m_tstrobe));

  // ------------------------------------------------------------ golden model
  reg [7:0] raw [0:H-1][0:W-1];
  reg [1:0] pat;
  integer errors = 0;

  function integer mir(input integer i, input integer n);
    begin
      if (i < 0)       mir = -i;
      else if (i >= n) mir = 2*(n-1) - i;
      else             mir = i;
    end
  endfunction

  function [23:0] ref_px(input integer x, input integer y);
    integer nl, nc, nr, cl, cc, cr, sl, sc, sr;
    integer xl, xr, yn, ys, xsum, diag, hs, vs;
    reg rr, rc, rp, cp;
    integer r, g, b;
    begin
      xl = mir(x-1, W); xr = mir(x+1, W); yn = mir(y-1, H); ys = mir(y+1, H);
      nl = raw[yn][xl]; nc = raw[yn][x]; nr = raw[yn][xr];
      cl = raw[y][xl];  cc = raw[y][x];  cr = raw[y][xr];
      sl = raw[ys][xl]; sc = raw[ys][x]; sr = raw[ys][xr];
      rr = pat[1]; rc = pat[0]; rp = y[0]; cp = x[0];
      xsum = nc + sc + cl + cr; diag = nl + nr + sl + sr;
      hs = cl + cr; vs = nc + sc;
      if (rp == rr && cp == rc)       begin r = cc; g = (xsum+2)/4; b = (diag+2)/4; end
      else if (rp != rr && cp != rc)  begin b = cc; g = (xsum+2)/4; r = (diag+2)/4; end
      else if (rp == rr)              begin r = (hs+1)/2; g = cc; b = (vs+1)/2; end
      else                            begin b = (hs+1)/2; g = cc; r = (vs+1)/2; end
      ref_px = {b[7:0], g[7:0], r[7:0]};
    end
  endfunction

  // -------------------------------------------------------------- APB tasks
  task apb_write(input [7:0] a, input [31:0] d);
    begin
      @(posedge PCLK); PSEL <= 1; PWRITE <= 1; PADDR <= a; PWDATA <= d; PENABLE <= 0;
      @(posedge PCLK); PENABLE <= 1;
      @(posedge PCLK); PSEL <= 0; PENABLE <= 0; PWRITE <= 0;
    end
  endtask

  task apb_read(input [7:0] a, output [31:0] d);
    begin
      @(posedge PCLK); PSEL <= 1; PWRITE <= 0; PADDR <= a; PENABLE <= 0;
      @(posedge PCLK); PENABLE <= 1;
      @(posedge PCLK); d = PRDATA; PSEL <= 0; PENABLE <= 0;
    end
  endtask

  // ---------------------------------------------------------- frame driver
  task idle(input integer n);
    integer i;
    begin
      for (i = 0; i < n; i = i + 1) begin
        @(posedge pix_clk); s_tvalid <= 0; s_tuser <= 0; s_tlast <= 0; s_tdata <= 16'hxxxx;
      end
    end
  endtask

  task send_frame;
    integer y, k, d;
    begin
      for (y = 0; y < H; y = y + 1) begin
        for (k = 0; k < WP; k = k + 1) begin
          @(posedge pix_clk);
          s_tvalid <= 1; s_tlast <= 0;
          s_tdata  <= {raw[y][2*k+1], raw[y][2*k]};
          s_tuser  <= { (y == H-1 && k == WP-1), 1'b1, (y == 0 && k == 0) };
        end
        // b2p_axis style trailing dummy cycles, then tlast
        for (d = 0; d < 4; d = d + 1) begin
          @(posedge pix_clk); s_tvalid <= 1; s_tuser <= 3'b000; s_tlast <= (d == 3); s_tdata <= 16'hDEAD;
        end
        idle(12);
      end
      // dummy lines after the frame (tvalid with lv = 0)
      for (y = 0; y < 3; y = y + 1) begin
        for (k = 0; k < WP + 4; k = k + 1) begin
          @(posedge pix_clk); s_tvalid <= 1; s_tuser <= 3'b000; s_tlast <= (k == WP+3); s_tdata <= 16'hBEEF;
        end
        idle(6);
      end
      idle(80);
    end
  endtask

  // ----------------------------------------------------------- output checker
  integer ox, oy, pairs, tlasts, sofs, eofs, frames_done;
  reg [47:0] exp48;
  integer fr;
  initial begin ox = 0; oy = 0; pairs = 0; tlasts = 0; sofs = 0; eofs = 0; frames_done = 0; end

  always @(posedge pix_clk) if (pix_rst_n) begin
    if (m_tvalid && m_tuser[1]) begin
      exp48 = {ref_px(ox+1, oy), ref_px(ox, oy)};
      if (m_tdata !== exp48) begin
        errors = errors + 1;
        if (errors < 12) $display("MISMATCH frame %0d x=%0d y=%0d got %012h exp %012h", fr, ox, oy, m_tdata, exp48);
      end
      if (m_tuser[0] !== ((ox == 0) && (oy == 0))) begin errors = errors + 1; $display("SOF flag wrong at x=%0d y=%0d", ox, oy); end
      if (m_tuser[2] !== ((ox == W-2) && (oy == H-1))) begin errors = errors + 1; $display("EOF flag wrong at x=%0d y=%0d", ox, oy); end
      if (m_tuser[0]) sofs = sofs + 1;
      if (m_tuser[2]) eofs = eofs + 1;
      pairs = pairs + 1;
      ox = ox + 2;
      if (ox == W) begin ox = 0; oy = oy + 1; end
      if (oy == H) begin oy = 0; end
    end
    if (m_tvalid && m_tlast) begin
      tlasts = tlasts + 1;
      if (m_tuser[1]) begin errors = errors + 1; $display("tlast beat has lv set"); end
    end
  end

  // ------------------------------------------------------------------- main
  integer x, y, f;
  reg [31:0] rd;
  initial begin
    fr = 0;
    repeat (8) @(posedge PCLK);
    PRESETn = 1; pix_rst_n = 1;
    repeat (8) @(posedge PCLK);

    apb_read(8'h00, rd);
    if (rd !== 32'h0001_0000) begin errors = errors + 1; $display("VERSION wrong %08h", rd); end

    for (f = 0; f < 4; f = f + 1) begin
      fr = f;
      pat = f[1:0];                          // RGGB, GRBG, GBRG, BGGR
      apb_write(8'h08, {30'd0, pat});
      repeat (40) @(posedge pix_clk);        // let the config xsum the clock domains
      for (y = 0; y < H; y = y + 1)
        for (x = 0; x < W; x = x + 1)
          raw[y][x] = $urandom;
      pairs = 0; tlasts = 0; sofs = 0; eofs = 0; ox = 0; oy = 0;
      send_frame;
      if (pairs !== WP*H)  begin errors = errors + 1; $display("frame %0d: pairs %0d expected %0d", f, pairs, WP*H); end
      if (tlasts !== H)    begin errors = errors + 1; $display("frame %0d: tlast beats %0d expected %0d", f, tlasts, H); end
      if (sofs !== 1 || eofs !== 1) begin errors = errors + 1; $display("frame %0d: sof %0d eof %0d", f, sofs, eofs); end
      frames_done = frames_done + 1;
    end

    apb_read(8'h0C, rd);
    if (rd[15:0] !== 16'd4) begin errors = errors + 1; $display("frame counter %0d expected 4", rd[15:0]); end
    apb_read(8'h10, rd);
    if (rd[7:0] !== WP[7:0]) begin errors = errors + 1; $display("width register %0d expected %0d", rd[7:0], WP); end

    if (errors == 0 && frames_done == 4) $display("SCOREBOARD PASS: 4 frames, all pixels, flags and APB registers match");
    else                                 $display("SCOREBOARD FAIL: %0d errors", errors);
    $finish;
  end

  initial begin
    #2000000;
    $display("SCOREBOARD FAIL: timeout");
    $finish;
  end

endmodule
