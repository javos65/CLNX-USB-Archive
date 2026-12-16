import os
"""CLU33 UVC ISP dashboard: live ISP controls over the serial port (view video in the Windows Camera app).

Requires: pip install pyserial
Serial protocol (firmware dbg_cmd.c, hex numbers, replies start with '='):
  ?            -> =OK ISPDBG 2   (2 = bulk commands WM / RM available)
  R a / W a v  -> APB read / write
  WM a step sum v0 v1 ...  -> checksummed bulk write;  RM a n -> bulk read
  SR r / SW r v-> IMX219 register read / write
  AE en t b    -> auto exposure;  AWB en br bb -> firmware white balance
  ST           -> =ST ae_en tgt band luma ana dig awb_en br bb
"""
import math
import queue
import threading
import time
import tkinter as tk
from tkinter import ttk

import serial
import serial.tools.list_ports

FE, DBY, CCM, GAM, CSC, TPG = 0x52C00, 0x52000, 0x52400, 0x52800, 0x53000, 0x50800
LOGO = 0x53400
CSC_STD = {  # CY0..CV2 (Q2.10) and offsets Y,U,V
    "BT.601 limited": ([263, 516, 100, -152, -298, 450, 450, -377, -73], [16, 128, 128]),
    "BT.601 full": ([306, 601, 117, -173, -339, 512, 512, -429, -83], [0, 128, 128]),
    "BT.709 limited": ([187, 629, 63, -103, -347, 450, 450, -409, -41], [16, 128, 128]),
    "BT.709 full": ([218, 732, 74, -117, -395, 512, 512, -465, -47], [0, 128, 128]),
}
CH_COLOUR = {"R": "#d62728", "G": "#2ca02c", "B": "#1f77b4"}


def sx(v, bits):
    """Sign-extend a register field."""
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


class Link:
    """Serial link: a reader thread splits '=' replies from log lines."""

    def __init__(self, log):
        self.ser, self.log = None, log
        self.replies = queue.Queue()
        self.lock = threading.Lock()

    def open(self, port, baud=115200):
        self.close()
        self.ser = serial.Serial(port, baud, timeout=0.1)
        threading.Thread(target=self._rx, daemon=True).start()

    def close(self):
        if self.ser:
            s, self.ser = self.ser, None
            s.close()

    def _rx(self):
        buf = b""
        while self.ser:
            try:
                buf += self.ser.read(256)
            except Exception:
                break
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                text = line.decode(errors="replace").strip()
                if text.startswith("="):
                    self.replies.put(text)
                elif text:
                    self.log(text)

    SETTLE_S = 0.05        # minimum gap between any two commands
    SETTLE_SENSOR_S = 0.4  # after a sensor (I2C) write or AE/AWB change, let the camera adapt

    def cmd(self, text, timeout=0.5, quiet=False, retries=3):
        wait = getattr(self, "next_ok", 0.0) - time.time()
        if wait > 0:
            time.sleep(wait)
        if not self.ser:
            return None
        reply = None
        with self.lock:
            # Old firmware polled its receiver and could lose characters, so send
            # paced and retry. Every command here is safe to repeat.
            for attempt in range(retries):
                while not self.replies.empty():
                    self.replies.get_nowait()
                self.ser.write(b"\r")  # flush any half-received line on the target
                time.sleep(0.005)
                if self.bulk:          # firmware 2: interrupt + FIFO receive, send at full speed
                    self.ser.write((text + "\r").encode())
                else:
                    for ch in (text + "\r").encode():
                        self.ser.write(bytes([ch]))
                        self.ser.flush()
                        time.sleep(0.002)
                try:
                    reply = self.replies.get(timeout=timeout)
                except queue.Empty:
                    reply = None
                if reply and not reply.startswith("=ERR"):
                    break
                if attempt < retries - 1:
                    self.log(f"  retry {attempt + 1}: {text[:40]}  ({reply or 'no reply'})")
        slow = text[:2].upper() in ("SW", "AE", "AW")
        self.next_ok = time.time() + (self.SETTLE_SENSOR_S if slow else self.SETTLE_S)
        if not quiet:
            self.log(f"> {text[:60]}   {reply or '(no reply)'}")
        return reply

    def rd(self, addr):
        r = self.cmd(f"R {addr:x}", quiet=True)
        try:
            return int(r.split()[2], 16) if r and r.startswith("=R") else None
        except (IndexError, ValueError):
            return None

    bulk = False  # set by the dashboard when the firmware answers "=OK ISPDBG 2"

    def wm(self, addr, vals, step=4, quiet=True):
        """Write many registers in one checksummed line (firmware 2+), else one by one.
        step 4 = consecutive registers, step 0 = same register (e.g. gamma data port)."""
        vals = [v & 0xFFFFFFFF for v in vals]
        if not self.bulk:
            ok = True
            for i, v in enumerate(vals):
                r = self.wr(addr + i * step, v, quiet=True)
                ok = ok and bool(r and r.startswith("=W"))
            return ok
        for i in range(0, len(vals), 64):
            chunk = vals[i:i + 64]
            a = addr + i * step
            s = (a + step + sum(chunk)) & 0xFFFF
            r = self.cmd(f"WM {a:x} {step:x} {s:x} " + " ".join(f"{v:x}" for v in chunk), quiet=quiet, timeout=1.0)
            if not (r and r.startswith("=WM")):
                return False
        return True

    def rm(self, addr, count):
        """Read count consecutive registers (firmware 2+), else one by one."""
        if self.bulk:
            r = self.cmd(f"RM {addr:x} {count:x}", quiet=True)
            if r and r.startswith("=RM"):
                try:
                    return [int(x, 16) for x in r.split()[2:2 + count]]
                except ValueError:
                    pass
        return [self.rd(addr + 4 * i) for i in range(count)]

    def wr(self, addr, val, quiet=False, retries=3):
        return self.cmd(f"W {addr:x} {val & 0xFFFFFFFF:x}", quiet=quiet, retries=retries)


class Dashboard(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("CLU33 UVC ISP dashboard")
        self.link = Link(self._log_async)
        self.logq = queue.Queue()
        self.jobs = queue.Queue()
        threading.Thread(target=self._worker, daemon=True).start()
        self.vars = {}
        self.st_text = self.wb_text = None
        self._build()
        self.after(30, self._tick)
        self.after(1000, self._status_tick)
        self.protocol("WM_DELETE_WINDOW", self._quit)

    # ================================================================ layout
    def _build(self):
        top = ttk.Frame(self, padding=4)
        top.pack(fill="x")
        ttk.Label(top, text="COM").pack(side="left")
        self.port = ttk.Combobox(top, width=10, values=self._ports())
        self.port.pack(side="left")
        ttk.Button(top, text="Refresh", command=lambda: self.port.configure(values=self._ports())).pack(side="left")
        # tk.Button (not ttk) so the background colour can be set on Windows
        self.conn_btn = tk.Button(top, text="Connect", width=10, command=self._bg(self._connect))
        self.conn_btn.pack(side="left", padx=(0, 16))
        self.conn_default_bg = self.conn_btn.cget("bg")
        ttk.Button(top, text="Save settings (cam_settings.h)", command=self._save_settings).pack(side="left")
        self.stat = ttk.Label(top, text="not connected")
        self.stat.pack(side="right")

        nb = ttk.Notebook(self)
        nb.pack(fill="both", expand=True)
        for name, fn in [("Exposure", self._tab_ae), ("White balance", self._tab_wb), ("Front end", self._tab_fe),
                         ("Sensor", self._tab_sensor), ("Debayer / enables", self._tab_pipe), ("CCM", self._tab_ccm),
                         ("Gamma", self._tab_gamma), ("CSC", self._tab_csc), ("Logo", self._tab_logo), ("Raw regs", self._tab_raw)]:
            f = ttk.Frame(nb, padding=8)
            nb.add(f, text=name)
            fn(f)

        self.logbox = tk.Text(self, height=8, font=("Consolas", 9))
        self.logbox.pack(fill="x")

    # ---------- small widget helpers ----------
    def _send_later(self, key, cb):
        self.jobs.put((key, cb))

    def _scale(self, parent, key, label, lo, hi, init, cb, res=1, length=260):
        """Labelled horizontal slider; sends on release. Integer or float (res < 1)."""
        row = ttk.Frame(parent)
        row.pack(fill="x", pady=1)
        ttk.Label(row, text=label, width=22).pack(side="left")
        v = (tk.DoubleVar if res < 1 else tk.IntVar)(value=init)
        self.vars[key] = v
        s = tk.Scale(row, from_=lo, to=hi, resolution=res, orient="horizontal", variable=v,
                     length=length, showvalue=True)
        s.pack(side="left", fill="x", expand=True)
        s.bind("<ButtonRelease-1>", lambda e: self._send_later(key, cb))
        return v

    def _mslider(self, grid, r, c, key, lo, hi, res, init, cb):
        """Slider inside a matrix grid; sends on release."""
        v = (tk.DoubleVar if res < 1 else tk.IntVar)(value=init)
        self.vars[key] = v
        s = tk.Scale(grid, from_=lo, to=hi, resolution=res, orient="horizontal", variable=v,
                     length=130, showvalue=True)
        s.grid(row=r, column=c, padx=2, pady=1)
        s.bind("<ButtonRelease-1>", lambda e: self._send_later(key.split("_")[0], cb))
        return v

    def _check(self, parent, key, label, init, cb):
        v = tk.IntVar(value=init)
        self.vars[key] = v
        ttk.Checkbutton(parent, text=label, variable=v, command=lambda: self._send_later(key, cb)).pack(anchor="w")
        return v

    def _set_vars(self, values):
        """Set tk variables from the worker thread (runs on the window thread)."""
        def apply():
            for k, val in values.items():
                if k in self.vars:
                    self.vars[k].set(val)
        self.after(0, apply)

    # ================================================================ Save as cam_settings.h
    SETTINGS_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                 "..", "clu33_uvc", "software", "RDFW_UVC", "src", "uvc"))

    def _save_settings(self):
        """Write every dashboard setting as a C header the RISC-V firmware applies at start-up."""
        from tkinter import filedialog, messagebox
        path = filedialog.asksaveasfilename(title="Save settings", initialdir=self.SETTINGS_DIR,
                                            initialfile="cam_settings.h", defaultextension=".h",
                                            filetypes=[("C header", "*.h")])
        if not path:
            return
        try:
            with open(path, "w", newline="\n") as fh:
                fh.write(self._settings_header())
        except OSError as e:
            messagebox.showerror("Save settings", str(e))
            return
        self._log_async(f"settings saved to {path}; rebuild the firmware to make them the start-up defaults")

    def _settings_header(self):
        v = {k: x.get() for k, x in self.vars.items()}
        i = lambda x: int(round(x))
        clamp = lambda x, lo, hi: max(lo, min(hi, x))
        wb = {"fw": 0, "hw": 1, "man": 2}[self.wb_mode.get()]
        ccm = [clamp(i(v[f"ccm_m{k}"] * 1024), -4096, 4095) for k in range(9)]
        ccm_o = [clamp(i(v[f"ccm_o{k}"]), -256, 255) for k in range(3)]
        csc = [clamp(i(v[f"csc_m{k}"] * 1024), -2048, 2047) for k in range(9)]
        csc_o = [i(v[f"csc_o{k}"]) for k in range(3)]
        arr = lambda xs: "{ " + ", ".join(str(x) for x in xs) + " }"

        def table(c):
            t = self._g_table(c)
            rows = [", ".join(f"{x:3d}" for x in t[k:k + 16]) for k in range(0, 256, 16)]
            return "{ \\\n    " + ", \\\n    ".join(rows) + " }"

        L = ["/* cam_settings.h - start-up defaults for the CLU33 UVC ISP.",
             " * Written by tools/isp_dashboard.py (Save settings). isp_init.c applies these",
             " * at boot when this file exists; delete it to return to the built-in defaults.",
             " * Rebuild the firmware (and the bitstream, for the memory init) after saving. */",
             "#ifndef CAM_SETTINGS_H", "#define CAM_SETTINGS_H", "",
             "#define CAM_SETTINGS_VERSION  1",
             f'#define CAM_SETTINGS_SAVED    "{time.strftime("%Y-%m-%d %H:%M:%S")}"', "",
             "/* exposure (firmware AE) and sensor */",
             f"#define CAM_AE_ENABLE         {i(v['ae_en'])}",
             f"#define CAM_AE_TARGET         {i(v['ae_tgt'])}",
             f"#define CAM_AE_BAND           {i(v['ae_band'])}",
             f"#define CAM_SENSOR_ANA_GAIN   {i(v['s_ana'])}",
             f"#define CAM_SENSOR_DIG_GAIN   0x{i(v['s_dig']):03X}",
             f"#define CAM_SENSOR_ORIENT     {i(v['s_hflip']) | (i(v['s_vflip']) << 1)}    /* reg 0x172: bit0 H mirror, bit1 V flip */", "",
             "/* white balance: 0 firmware auto, 1 hardware auto, 2 manual; values x1024 */",
             f"#define CAM_WB_MODE           {wb}",
             f"#define CAM_AWB_BIAS_R        {i(v['awb_r'] * 1024)}",
             f"#define CAM_AWB_BIAS_B        {i(v['awb_b'] * 1024)}",
             f"#define CAM_WB_GAIN_R         {clamp(i(v['wb_R'] * 1024), 0, 4095)}",
             f"#define CAM_WB_GAIN_G         {clamp(i(v['wb_G'] * 1024), 0, 4095)}",
             f"#define CAM_WB_GAIN_B         {clamp(i(v['wb_B'] * 1024), 0, 4095)}", "",
             "/* RAW front end */",
             f"#define CAM_FE_ENABLE         {i(v['fe_en'])}",
             f"#define CAM_FE_BLACK          {i(v['fe_blk'])}",
             f"#define CAM_FE_DGAIN          {clamp(i(v['fe_dg'] * 256), 0, 4095)}    /* x256 */", "",
             "/* debayer */",
             f"#define CAM_DEBAYER_ENABLE    {i(v['dby_en'])}",
             f"#define CAM_DEBAYER_PATTERN   {i(v['dby_pat'])}", "",
             "/* colour matrix, x1024 */",
             f"#define CAM_CCM_ENABLE        {i(v['ccm_en'])}",
             f"#define CAM_CCM_MATRIX        {arr(ccm)}",
             f"#define CAM_CCM_OFFSET        {arr(ccm_o)}", "",
             "/* gamma: one 256-entry table per channel */",
             f"#define CAM_GAMMA_ENABLE      {i(v['gam_en'])}",
             f"#define CAM_GAMMA_R           {table('R')}",
             f"#define CAM_GAMMA_G           {table('G')}",
             f"#define CAM_GAMMA_B           {table('B')}", "",
             "/* colour space converter, x1024; CTRL bit0 enable, bit1 chroma average, bit2 swap U/V */",
             f"#define CAM_CSC_CTRL          {i(v['csc_en']) | (i(v['csc_avg']) << 1) | (i(v['csc_swap']) << 2)}",
             f"#define CAM_CSC_MATRIX        {arr(csc)}",
             f"#define CAM_CSC_OFFSET        {arr(csc_o)}", "",
             "/* logo overlay; CTRL bit0 enable, [2:1] corner, bit3 mirror, bit4 upside down; MARGIN {Y<<16 | X} */",
             f"#define CAM_LOGO_CTRL         0x{i(v['logo_en']) | (self.LOGO_CORNERS.index(self.logo_corner.get()) << 1) | (i(v['logo_mirror']) << 3) | (i(v['logo_flip']) << 4):02x}u",
             f"#define CAM_LOGO_MARGIN       0x{((i(v['logo_my']) & 0xFFF) << 16) | (i(v['logo_mx']) & 0xFFE):08x}u",
             f"#define CAM_LOGO_ALPHA        {i(v['logo_alpha'])}u",
             f"#define CAM_LOGO_COLOR1       0x{self.logo_col[0]:06x}u",
             f"#define CAM_LOGO_COLOR2       0x{self.logo_col[1]:06x}u",
             f"#define CAM_LOGO_COLOR3       0x{self.logo_col[2]:06x}u", "",
             "#endif /* CAM_SETTINGS_H */", ""]
        return "\n".join(L)

    # ================================================================ Exposure
    def _tab_ae(self, f):
        self._check(f, "ae_en", "Auto exposure (firmware, sets sensor gains)", 1, self._send_ae)
        self._scale(f, "ae_tgt", "Target luma (linear)", 5, 200, 50, self._send_ae)
        self._scale(f, "ae_band", "Dead band", 1, 40, 6, self._send_ae)
        ttk.Separator(f).pack(fill="x", pady=6)
        self.st_lbl = ttk.Label(f, text="status: -", justify="left", font=("Consolas", 9))
        self.st_lbl.pack(anchor="w")

    def _send_ae(self):
        v = self.vars
        self.link.cmd(f"AE {v['ae_en'].get()} {v['ae_tgt'].get():x} {v['ae_band'].get():x}")

    # ================================================================ White balance
    def _tab_wb(self, f):
        ttk.Label(f, text="Who sets the white balance gains in the RAW front end:").pack(anchor="w")
        self.wb_mode = tk.StringVar(value="fw")
        for val, text in [("fw", "Firmware auto: grey world with colour bias (default)"),
                          ("hw", "Hardware auto: grey world inside the front end, no bias"),
                          ("man", "Manual: the gains below")]:
            ttk.Radiobutton(f, text=text, value=val, variable=self.wb_mode,
                            command=lambda: self._send_later("wbmode", self._send_wb_mode)).pack(anchor="w")
        box = ttk.LabelFrame(f, text="Firmware auto: colour bias (1.000 = neutral)", padding=4)
        box.pack(fill="x", pady=4)
        self._scale(box, "awb_r", "Red bias  (warmer >)", 0.50, 2.00, 0.967, self._send_wb_mode, res=0.005)
        self._scale(box, "awb_b", "Blue bias (cooler >)", 0.50, 2.00, 1.104, self._send_wb_mode, res=0.005)
        box = ttk.LabelFrame(f, text="Manual gains (1.000 = unity)", padding=4)
        box.pack(fill="x", pady=4)
        for c in "RGB":
            self._scale(box, "wb_" + c, f"Gain {c}", 0.25, 3.99, 1.0, self._send_wb_manual, res=0.01)
        ttk.Button(f, text="Copy the gains in use now into Manual",
                   command=self._bg(self._wb_copy_current)).pack(anchor="w", pady=2)
        self.wb_lbl = ttk.Label(f, text="gains in use: -", font=("Consolas", 9), justify="left")
        self.wb_lbl.pack(anchor="w", pady=4)

    def _fe_ctrl(self):
        return self.vars["fe_en"].get() | ((self.wb_mode.get() == "hw") << 1)

    def _send_wb_mode(self):
        v, mode = self.vars, self.wb_mode.get()
        br, bb = round(v["awb_r"].get() * 1024), round(v["awb_b"].get() * 1024)
        self.link.cmd(f"AWB {int(mode == 'fw')} {br:x} {bb:x}")
        self.link.wr(FE + 4, self._fe_ctrl())
        if mode == "man":
            self._send_wb_manual()

    def _send_wb_manual(self):
        if self.wb_mode.get() != "man":
            self._log_async("manual gains are used only in Manual mode")
            return
        g = [max(0, min(4095, round(self.vars["wb_" + c].get() * 1024))) for c in "RGB"]
        self.link.wm(FE + 0x14, g)
        self._log_async(f"manual WB gains R {g[0] / 1024:.2f} G {g[1] / 1024:.2f} B {g[2] / 1024:.2f}")

    def _wb_copy_current(self):
        r = self.link.rm(FE + 0x34, 3)
        if None not in r:
            self._set_vars({"wb_R": r[0] / 1024, "wb_G": r[1] / 1024, "wb_B": r[2] / 1024})

    # ================================================================ Front end
    def _tab_fe(self, f):
        self._check(f, "fe_en", "Front end enable (black level, gains)", 1, lambda: self.link.wr(FE + 4, self._fe_ctrl()))
        self._scale(f, "fe_blk", "Black level (RAW10)", 0, 255, 64, lambda: self.link.wr(FE + 0x0C, self.vars["fe_blk"].get()))
        self._scale(f, "fe_dg", "Digital gain", 0.25, 8.0, 1.0,
                    lambda: self.link.wr(FE + 0x10, round(self.vars["fe_dg"].get() * 256)), res=0.01)
        ttk.Label(f, text="White balance gains: see the White balance tab.").pack(anchor="w", pady=6)
        ttk.Button(f, text="Read back from board", command=self._bg(self._read_fe)).pack(anchor="w")

    def _read_fe(self):
        r = self.link.rm(FE + 0x04, 4)   # CTRL, PATTERN, BLACK, DGAIN
        if None in r:
            return
        mode = "hw" if r[0] & 2 else None
        self._set_vars({"fe_en": r[0] & 1, "fe_blk": r[2], "fe_dg": r[3] / 256})
        if mode:
            self.after(0, self.wb_mode.set, mode)

    # ================================================================ Sensor
    def _tab_sensor(self, f):
        ttk.Label(f, text="IMX219 over I2C. Turn auto exposure off first, or it overrides these.").pack(anchor="w")
        self._scale(f, "s_ana", "Analog gain (0x157)", 0, 232, 0xA0,
                    lambda: self.link.cmd(f"SW 157 {self.vars['s_ana'].get():x}"))
        self._scale(f, "s_dig", "Digital gain (0x158/9)", 0x100, 0xFFF, 0x1A0, self._send_sdig)
        self._check(f, "s_hflip", "H mirror", 0, self._send_orient)
        self._check(f, "s_vflip", "V flip", 1, self._send_orient)   # firmware starts the sensor with 0x172 = 0x02
        ttk.Button(f, text="Read chip ID", command=self._bg(lambda: self.link.cmd("SR 0") or self.link.cmd("SR 1"))).pack(anchor="w", pady=4)

    def _send_sdig(self):
        d = self.vars["s_dig"].get()
        self.link.cmd(f"SW 158 {d >> 8:x}")
        self.link.cmd(f"SW 159 {d & 0xFF:x}")

    def _send_orient(self):
        h, v = self.vars["s_hflip"].get(), self.vars["s_vflip"].get()
        self.link.cmd(f"SW 172 {h | (v << 1):x}")
        # IMX219: the Bayer order follows the readout direction. Unflipped it is RGGB;
        # V flip moves red to the odd row, H mirror to the odd column. Pattern code {row,col}.
        pat = (v << 1) | h
        self._set_vars({"dby_pat": pat})
        self.link.wr(DBY + 8, pat)
        self.link.wr(FE + 8, pat)
        self._log_async(f"orientation H {h} V {v}: Bayer pattern {['RGGB', 'GRBG', 'GBRG', 'BGGR'][pat]} (debayer and front end)")

    # ================================================================ Debayer / enables
    def _tab_pipe(self, f):
        self._check(f, "dby_en", "Debayer enable", 1, lambda: self._rmw(DBY + 4, 1, self.vars["dby_en"].get()))
        self._scale(f, "dby_pat", "Bayer pattern (debayer + front end)", 0, 3, 2, self._send_pattern)
        ttk.Separator(f).pack(fill="x", pady=6)
        self._check(f, "ccm_en", "Colour matrix (CCM) enable", 1, lambda: self.link.wr(CCM + 4, self.vars["ccm_en"].get()))
        self._check(f, "gam_en", "Gamma enable", 1, lambda: self.link.wr(GAM + 4, self.vars["gam_en"].get()))
        ttk.Separator(f).pack(fill="x", pady=6)
        self._check(f, "tpg", "YUY2 test pattern instead of the camera", 0, lambda: self.link.wr(TPG + 4, self.vars["tpg"].get()))

    def _send_pattern(self):
        p = self.vars["dby_pat"].get()
        self.link.wr(DBY + 8, p)
        self.link.wr(FE + 8, p)   # the front end needs the same order to know which samples are red

    def _rmw(self, addr, mask, bit):
        cur = self.link.rd(addr)
        if cur is not None:
            self.link.wr(addr, (cur & ~mask) | (mask if bit else 0))

    # ================================================================ CCM
    @staticmethod
    def _sat_matrix(s):
        lr, lg, lb = 0.299, 0.587, 0.114
        return [lr + s * (1 - lr), lg * (1 - s), lb * (1 - s),
                lr * (1 - s), lg + s * (1 - lg), lb * (1 - s),
                lr * (1 - s), lg * (1 - s), lb + s * (1 - lb)]

    def _tab_ccm(self, f):
        ttk.Label(f, text="out = M x [R G B] + offset.  1.00 = unity. A slider sends the whole matrix when released.").pack(anchor="w")
        grid = ttk.Frame(f)
        grid.pack(anchor="w", pady=4)
        for j, h in enumerate(["", "x R in", "x G in", "x B in", "offset"]):
            ttk.Label(grid, text=h).grid(row=0, column=j)
        ident = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        for r, name in enumerate(["R out", "G out", "B out"]):
            ttk.Label(grid, text=name).grid(row=r + 1, column=0, padx=4)
            for c in range(3):
                self._mslider(grid, r + 1, c + 1, f"ccm_m{r * 3 + c}", -2.0, 2.0, 0.01, ident[r * 3 + c], self._ccm_send)
            self._mslider(grid, r + 1, 4, f"ccm_o{r}", -64, 64, 1, 0, self._ccm_send)
        row = ttk.Frame(f)
        row.pack(anchor="w", pady=4)
        for text, s in [("Identity", 1.0), ("Saturation +30%", 1.3), ("Saturation -30%", 0.7), ("Grey", 0.0)]:
            ttk.Button(row, text=text, command=lambda s=s: self._ccm_preset(s)).pack(side="left")
        self._scale(f, "ccm_sat", "Saturation (x)", 0.0, 2.0, 1.0, lambda: self._ccm_preset(self.vars["ccm_sat"].get(), worker=True), res=0.05)
        ttk.Button(f, text="Read matrix from board", command=self._bg(self._ccm_read)).pack(anchor="w", pady=2)
        ttk.Label(f, text="Keep each row summing to about 1.0 so white stays white. New values apply at the next frame.").pack(anchor="w")

    def _ccm_preset(self, s, worker=False):
        vals = {f"ccm_m{i}": round(v, 2) for i, v in enumerate(self._sat_matrix(s))}
        vals.update({f"ccm_o{i}": 0 for i in range(3)})
        if worker:
            self._set_vars(vals)
            time.sleep(0.05)
            self._ccm_send()
        else:
            for k, v in vals.items():
                self.vars[k].set(v)
            self._send_later("ccm", self._ccm_send)

    def _ccm_send(self):
        m = [self.vars[f"ccm_m{i}"].get() for i in range(9)]
        off = [self.vars[f"ccm_o{i}"].get() for i in range(3)]
        regs = [max(-4096, min(4095, round(v * 1024))) & 0x1FFF for v in m]
        regs += [max(-256, min(255, int(o))) & 0x1FF for o in off]
        ok = self.link.wm(CCM + 0x08, regs)
        self._log_async(("CCM " + " ".join(f"{v:.2f}" for v in m) + f" off {off}") if ok else "CCM write failed")

    def _ccm_read(self):
        r = self.link.rm(CCM + 0x08, 12)
        if None in r:
            return
        vals = {f"ccm_m{i}": round(sx(r[i], 13) / 1024, 2) for i in range(9)}
        vals.update({f"ccm_o{i}": sx(r[9 + i], 9) for i in range(3)})
        self._set_vars(vals)

    # ================================================================ Gamma
    GKNOTS = 17  # control points at inputs 0, 16, 32 .. 255

    def _tab_gamma(self, f):
        top = ttk.Frame(f)
        top.pack(anchor="w")
        ttk.Label(top, text="Edit channel").pack(side="left")
        self.g_chan = ttk.Combobox(top, values=["All", "R", "G", "B"], state="readonly", width=5)
        self.g_chan.set("All")
        self.g_chan.pack(side="left")
        self.g_chan.bind("<<ComboboxSelected>>", lambda e: self._g_draw())
        self.g_exp = tk.DoubleVar(value=2.2)
        ttk.Label(top, text="  gamma").pack(side="left")
        ttk.Spinbox(top, from_=0.3, to=4.0, increment=0.1, width=5, textvariable=self.g_exp).pack(side="left")
        ttk.Button(top, text="Power curve", command=self._g_power).pack(side="left")
        ttk.Button(top, text="Linear", command=lambda: self._g_set(lambda x: x)).pack(side="left")
        ttk.Button(top, text="S-curve", command=lambda: self._g_set(lambda x: 0.5 - 0.5 * math.cos(math.pi * x))).pack(side="left")
        self.g_cv = tk.Canvas(f, width=320, height=320, bg="white", highlightthickness=1)
        self.g_cv.pack(pady=4, anchor="w")
        lin = [i / (self.GKNOTS - 1) for i in range(self.GKNOTS)]
        self.g_y = {c: [x ** (1 / 2.2) for x in lin] for c in "RGB"}
        self.g_drag = None
        self.g_cv.bind("<Button-1>", self._g_press)
        self.g_cv.bind("<B1-Motion>", self._g_move)
        self.g_cv.bind("<ButtonRelease-1>", self._g_release)
        self.g_sent = {}   # last table uploaded per channel
        self._g_draw()
        row = ttk.Frame(f)
        row.pack(anchor="w")
        ttk.Button(row, text="Upload all three curves", command=self._g_upload_start).pack(side="left")
        ttk.Button(row, text="Restore sRGB (hardware table)",
                   command=self._bg(lambda: self.link.wr(GAM + 0x14, 1))).pack(side="left", padx=6)
        ttk.Label(f, text="'All' edits R, G and B together; R, G or B edits only that curve.\n"
                          "Upload always sends each channel's own curve.").pack(anchor="w")

    def _g_sel(self):
        c = self.g_chan.get()
        return "RGB" if c == "All" else c

    def _g_set(self, fn):
        for c in self._g_sel():
            self.g_y[c] = [max(0.0, min(1.0, fn(i / (self.GKNOTS - 1)))) for i in range(self.GKNOTS)]
        self._g_draw()
        self._g_auto_upload()

    def _g_release(self, e):
        if self.g_drag is not None:
            self.g_drag = None
            self._g_auto_upload()

    def _g_auto_upload(self):
        """Send the curves that changed since the last upload (latest edit wins in the queue)."""
        tabs = {c: self._g_table(c) for c in "RGB"}
        self.jobs.put(("gamma", lambda: self._g_upload(tabs, only_changed=True)))

    def _g_power(self):
        try:
            g = max(0.1, float(self.g_exp.get()))
        except (tk.TclError, ValueError):
            return
        self._g_set(lambda x: x ** (1.0 / g))

    def _g_xy(self, c, i):
        return 10 + 300 * i / (self.GKNOTS - 1), 310 - 300 * self.g_y[c][i]

    def _g_draw(self):
        cv, sel = self.g_cv, self._g_sel()
        cv.delete("all")
        cv.create_rectangle(10, 10, 310, 310, outline="#bbb")
        cv.create_line(10, 310, 310, 10, fill="#ddd", dash=(3, 3))
        for c in "RGB":
            active = c in sel
            pts = [p for i in range(self.GKNOTS) for p in self._g_xy(c, i)]
            cv.create_line(*pts, fill=CH_COLOUR[c], width=2 if active else 1, dash=() if active else (2, 3))
            if active:
                for i in range(self.GKNOTS):
                    x, y = self._g_xy(c, i)
                    cv.create_oval(x - 4, y - 4, x + 4, y + 4, fill=CH_COLOUR[c], outline="")

    def _g_press(self, e):
        c = self._g_sel()[0]
        d = [(abs(self._g_xy(c, i)[0] - e.x) + abs(self._g_xy(c, i)[1] - e.y), i) for i in range(self.GKNOTS)]
        dist, i = min(d)
        self.g_drag = i if dist < 15 else None

    def _g_move(self, e):
        if self.g_drag is None:
            return
        y = max(0.0, min(1.0, (310 - e.y) / 300))
        for c in self._g_sel():
            self.g_y[c][self.g_drag] = y
        self._g_draw()

    def _g_table(self, c):
        ys, tab = self.g_y[c], []
        for x in range(256):
            p = x * (self.GKNOTS - 1) / 255
            i = min(int(p), self.GKNOTS - 2)
            tab.append(max(0, min(255, round((ys[i] + (ys[i + 1] - ys[i]) * (p - i)) * 255))))
        return tab

    def _g_upload_start(self):
        tabs = {c: self._g_table(c) for c in "RGB"}   # read here, on the window thread
        self.jobs.put((None, lambda: self._g_upload(tabs)))

    def _g_upload(self, tabs, only_changed=False):
        t0 = time.time()
        # Same curve for all three: one table with select = 3 (all). Otherwise R, G, B each.
        plan = [(3, tabs["R"])] if tabs["R"] == tabs["G"] == tabs["B"] else [(0, tabs["R"]), (1, tabs["G"]), (2, tabs["B"])]
        if only_changed:
            plan = [(s, tb) for s, tb in plan
                    if any(self.g_sent.get(c) != tb for c in (("R", "G", "B") if s == 3 else ("RGB"[s],)))]
            if not plan:
                return
        ok = True
        for sel, tab in plan:
            good = self._g_upload_one(sel, tab)
            ok &= good
            if good:
                for c in (("R", "G", "B") if sel == 3 else ("RGB"[sel],)):
                    self.g_sent[c] = tab
        self._log_async(f"gamma upload ({'one table, all channels' if len(plan) == 1 else 'R, G, B separately'}) "
                        f"{'done' if ok else 'FAILED'} in {time.time() - t0:.1f} s")

    def _g_upload_one(self, sel, tab):
        # The index auto-increments on each data write; it is set before every block,
        # so a block that failed its checksum can be sent again without shifting the table.
        self.link.wr(GAM + 0x08, sel, quiet=True)
        ok = True
        step = 64 if self.link.bulk else 1
        for k in range(0, 256, step):
            for _ in range(3):
                self.link.wr(GAM + 0x0C, k, quiet=True)
                if self.link.wm(GAM + 0x10, tab[k:k + step], step=0):
                    break
            else:
                ok = False
        return ok

    # ================================================================ CSC
    def _tab_csc(self, f):
        self._check(f, "csc_en", "CSC enable", 1, self._send_csc_ctrl)
        self._check(f, "csc_avg", "Average chroma of the pixel pair", 1, self._send_csc_ctrl)
        self._check(f, "csc_swap", "Swap U/V", 0, self._send_csc_ctrl)
        ttk.Label(f, text="Y/U/V = M x [R G B] + offset.  A slider sends the whole matrix when released.").pack(anchor="w", pady=(6, 0))
        grid = ttk.Frame(f)
        grid.pack(anchor="w", pady=4)
        for j, h in enumerate(["", "x R", "x G", "x B", "offset"]):
            ttk.Label(grid, text=h).grid(row=0, column=j)
        coef, off = CSC_STD["BT.601 limited"]
        for r, name in enumerate(["Y", "U (Cb)", "V (Cr)"]):
            ttk.Label(grid, text=name).grid(row=r + 1, column=0, padx=4)
            for c in range(3):
                self._mslider(grid, r + 1, c + 1, f"csc_m{r * 3 + c}", -1.0, 1.0, 0.005,
                              round(coef[r * 3 + c] / 1024, 3), self._csc_send)
            self._mslider(grid, r + 1, 4, f"csc_o{r}", -64 if r == 0 else 0, 128 if r == 0 else 255, 1, off[r], self._csc_send)
        row = ttk.Frame(f)
        row.pack(anchor="w", pady=4)
        for name in CSC_STD:
            ttk.Button(row, text=name, command=lambda n=name: self._csc_preset(n)).pack(side="left")
        ttk.Button(f, text="Read matrix from board", command=self._bg(self._csc_read)).pack(anchor="w", pady=2)

    def _send_csc_ctrl(self):
        v = self.vars
        self.link.wr(CSC + 4, v["csc_en"].get() | (v["csc_avg"].get() << 1) | (v["csc_swap"].get() << 2))

    def _csc_preset(self, name):
        coef, off = CSC_STD[name]
        for i, c in enumerate(coef):
            self.vars[f"csc_m{i}"].set(round(c / 1024, 3))
        for i, o in enumerate(off):
            self.vars[f"csc_o{i}"].set(o)
        self._send_later("csc", self._csc_send)

    def _csc_send(self):
        coef = [max(-2048, min(2047, round(self.vars[f"csc_m{i}"].get() * 1024))) for i in range(9)]
        off = [int(self.vars[f"csc_o{i}"].get()) for i in range(3)]
        # 9 coefficients (0x08..0x28) and 3 offsets (0x2C..0x34) are consecutive: one bulk write
        regs = [c & 0xFFF for c in coef] + [o & 0x1FF for o in off]
        ok = self.link.wm(CSC + 0x08, regs)
        self._log_async(f"CSC {coef} off {off}" if ok else "CSC write failed")

    def _csc_read(self):
        r = self.link.rm(CSC + 0x08, 12)
        if None in r:
            return
        vals = {f"csc_m{i}": round(sx(r[i], 12) / 1024, 3) for i in range(9)}
        vals.update({f"csc_o{i}": sx(r[9 + i], 9) for i in range(3)})
        self._set_vars(vals)

    # ================================================================ Logo
    LOGO_CORNERS = ["Top left", "Top right", "Bottom left", "Bottom right"]

    def _tab_logo(self, f):
        self._check(f, "logo_en", "Logo enable", 1, self._logo_ctrl)
        row = ttk.Frame(f)
        row.pack(anchor="w", pady=2)
        ttk.Label(row, text="Corner", width=22).pack(side="left")
        self.logo_corner = tk.StringVar(value=self.LOGO_CORNERS[0])
        cb = ttk.Combobox(row, textvariable=self.logo_corner, values=self.LOGO_CORNERS, state="readonly", width=14)
        cb.pack(side="left")
        cb.bind("<<ComboboxSelected>>", lambda e: self._send_later("logo", self._logo_ctrl))
        self._check(f, "logo_mirror", "Mirror (left-right)", 1, self._logo_ctrl)
        self._check(f, "logo_flip", "Upside down", 0, self._logo_ctrl)
        self._scale(f, "logo_mx", "Margin X (pixels)", 0, 1024, 16, self._logo_margin, res=2)
        self._scale(f, "logo_my", "Margin Y (lines)", 0, 720, 16, self._logo_margin)
        self._scale(f, "logo_alpha", "Opacity (0..256)", 0, 256, 256, self._logo_alpha)
        self.logo_col = [0x000000, 0xFFE01D, 0x3C3C3C]
        self.logo_btn = []
        for i, name in enumerate(["Text colour", "Logo mark colour", "Edge colour"]):
            r = ttk.Frame(f)
            r.pack(anchor="w", pady=1)
            ttk.Label(r, text=name, width=22).pack(side="left")
            b = tk.Button(r, width=10, bg=f"#{self.logo_col[i]:06x}", command=lambda k=i: self._logo_pick(k))
            b.pack(side="left")
            self.logo_btn.append(b)
        ttk.Button(f, text="Read logo settings from board", command=self._bg(self._logo_read)).pack(anchor="w", pady=4)

    def _logo_ctrl(self):
        v = self.vars
        c = self.LOGO_CORNERS.index(self.logo_corner.get())
        self.link.wr(LOGO + 4, v["logo_en"].get() | (c << 1) | (v["logo_mirror"].get() << 3) | (v["logo_flip"].get() << 4))

    def _logo_margin(self):
        mx = int(self.vars["logo_mx"].get()) & 0xFFE
        self.link.wr(LOGO + 8, mx | (int(self.vars["logo_my"].get()) << 16))

    def _logo_alpha(self):
        self.link.wr(LOGO + 0x18, int(self.vars["logo_alpha"].get()))

    def _logo_pick(self, k):
        from tkinter import colorchooser
        rgb, hx = colorchooser.askcolor(color=f"#{self.logo_col[k]:06x}", parent=self)
        if not hx:
            return
        self.logo_col[k] = int(hx[1:], 16)
        self.logo_btn[k].configure(bg=hx)
        self._send_later("logo_c", lambda: self.link.wr(LOGO + 0x0C + 4 * k, self.logo_col[k]))

    def _logo_read(self):
        r = self.link.rm(LOGO + 0x04, 6)   # CTRL MARGIN COL1 COL2 COL3 ALPHA
        if None in r:
            return
        self._set_vars(dict(logo_en=r[0] & 1, logo_mirror=(r[0] >> 3) & 1, logo_flip=(r[0] >> 4) & 1,
                            logo_mx=r[1] & 0xFFF, logo_my=(r[1] >> 16) & 0xFFF, logo_alpha=r[5] & 0x1FF))
        def ui():
            self.logo_corner.set(self.LOGO_CORNERS[(r[0] >> 1) & 3])
            for i in range(3):
                self.logo_col[i] = r[2 + i] & 0xFFFFFF
                self.logo_btn[i].configure(bg=f"#{self.logo_col[i]:06x}")
        self.after(0, ui)

    # ================================================================ Raw regs
    def _tab_raw(self, f):
        ttk.Label(f, text="Address (hex)").pack(anchor="w")
        a = ttk.Entry(f)
        a.pack(fill="x")
        ttk.Label(f, text="Value (hex)").pack(anchor="w")
        v = ttk.Entry(f)
        v.pack(fill="x")
        ttk.Button(f, text="Read", command=self._bg(lambda: self._raw_rd(a, v))).pack(anchor="w")
        ttk.Button(f, text="Write", command=self._bg(lambda: self.link.wr(int(a.get(), 16), int(v.get(), 16)))).pack(anchor="w")
        ttk.Button(f, text="Read block versions", command=self._bg(self._versions)).pack(anchor="w", pady=6)

    def _raw_rd(self, a, v):
        r = self.link.rd(int(a.get(), 16))
        if r is not None:
            self._log_async(f"R {a.get()} = {r:08x}")
            self.after(0, lambda: (v.delete(0, "end"), v.insert(0, f"{r:08x}")))

    def _versions(self):
        for name, base in [("debayer", DBY), ("ccm", CCM), ("gamma", GAM), ("rawfe", FE), ("csc", CSC), ("logo", LOGO)]:
            r = self.link.rd(base)
            self._log_async(f"{name:8s} 0x{base:05x} version {r:08x}" if r is not None else f"{name} no reply")

    # ================================================================ connection
    def _ports(self):
        return [p.device for p in serial.tools.list_ports.comports()]

    def _connect(self):
        if getattr(self, 'connected', False):   # second press: disconnect
            try:
                self.link.close()
            except Exception:
                pass
            self.after(0, self._set_conn, False, f"{self.port.get()}: disconnected")
            return
        try:
            self.link.bulk = False
            self.link.open(self.port.get())
            r = self.link.cmd("?")
            ok = bool(r and r.startswith("=OK"))
            self.link.bulk = bool(ok and r.split()[-1].isdigit() and int(r.split()[-1]) >= 2)
            if ok:
                self._log_async("firmware bulk commands: " + ("yes" if self.link.bulk else "no (old firmware, slow path)"))
            self.after(0, self._set_conn, ok, f"{self.port.get()}: {r or 'no reply (firmware?)'}")
            if ok:
                self._read_all()
        except Exception as e:
            self.after(0, self._set_conn, False, f"error: {e}")

    def _read_all(self):
        """Read every setting back from the board, so the controls show what the camera really uses."""
        L, vals = self.link, {}
        st = L.cmd("ST", quiet=True)
        f = st.split() if st and st.startswith("=ST") else []
        awb_en = None
        if len(f) >= 10:   # =ST ae_en target band luma ana dig awb_en bias_r bias_b (decimal)
            ae, tgt, band, _, ana, dig, awb_en, br, bb = (int(x) for x in f[1:10])
            vals.update(ae_en=ae, ae_tgt=tgt, ae_band=band, s_ana=ana, s_dig=dig,
                        awb_r=round(br / 1024, 3), awb_b=round(bb / 1024, 3))
        r = L.cmd("SR 172", quiet=True)
        if r and r.startswith("=SR"):
            o = int(r.split()[2], 16)
            vals.update(s_hflip=o & 1, s_vflip=(o >> 1) & 1)
        fe = L.rm(FE + 0x04, 7)   # CTRL PATTERN BLACK DGAIN WB_R WB_G WB_B
        if None not in fe:
            vals.update(fe_en=fe[0] & 1, fe_blk=fe[2], fe_dg=round(fe[3] / 256, 2),
                        wb_R=round(fe[4] / 1024, 2), wb_G=round(fe[5] / 1024, 2), wb_B=round(fe[6] / 1024, 2))
            mode = "hw" if fe[0] & 2 else ("fw" if awb_en else "man")
            self.after(0, self.wb_mode.set, mode)
        for key, addr, mask in [("dby_en", DBY + 4, 1), ("dby_pat", DBY + 8, 3), ("ccm_en", CCM + 4, 1),
                                ("gam_en", GAM + 4, 1), ("tpg", TPG + 4, 1)]:
            v = L.rd(addr)
            if v is not None:
                vals[key] = v & mask
        c = L.rd(CSC + 4)
        if c is not None:
            vals.update(csc_en=c & 1, csc_avg=(c >> 1) & 1, csc_swap=(c >> 2) & 1)
        self._set_vars(vals)
        self._ccm_read()
        self._csc_read()
        self._logo_read()
        # gamma: read each channel at the 17 knots
        ys = {}
        for sel, ch in enumerate("RGB"):
            L.wr(GAM + 0x08, sel, quiet=True)
            pts = []
            for i in range(self.GKNOTS):
                L.wr(GAM + 0x0C, round(i * 255 / (self.GKNOTS - 1)), quiet=True)
                v = L.rd(GAM + 0x10)
                pts.append(None if v is None else (v & 0xFF) / 255)
            if None not in pts:
                ys[ch] = pts
        def apply_gamma():
            self.g_y.update(ys)
            self.g_sent = {c: self._g_table(c) for c in ys}
            self._g_draw()
        self.after(0, apply_gamma)
        self._log_async(f"read all settings from the board ({len(vals)} values, gamma {''.join(ys) or 'not read'})")

    def _set_conn(self, ok, text):
        """Green Disconnect button when the board answered '?' with =OK, default colour otherwise."""
        self.connected = ok
        if ok:
            self.conn_btn.configure(bg="#2e9e44", fg="white", activebackground="#258a3a", text="Disconnect")
        else:
            self.conn_btn.configure(bg=self.conn_default_bg, fg="black", text="Connect")
        self.stat.configure(text=text)

    # ================================================================ worker
    def _bg(self, fn):
        return lambda: self.jobs.put((None, fn))

    def _worker(self):
        while True:
            # Collect everything queued right now; for a slider, checkbox or matrix only its
            # latest setting is sent, so dragging does not flood the camera.
            batch = [self.jobs.get()]
            time.sleep(0.05)
            while not self.jobs.empty():
                batch.append(self.jobs.get_nowait())
            latest = {}
            for i, (key, fn) in enumerate(batch):
                latest[key if key is not None else ("btn", i)] = fn
            for fn in latest.values():
                try:
                    fn()
                except Exception as e:
                    self._log_async(f"error: {e}")

    # ================================================================ periodic
    def _log_async(self, text):
        self.logq.put(text)

    def _tick(self):
        while not self.logq.empty():
            self.logbox.insert("end", self.logq.get_nowait() + "\n")
            self.logbox.see("end")
        self.after(30, self._tick)

    def _status_tick(self):
        # Only one poll at a time, and Tk widgets are touched only from this (main) thread.
        if self.st_text:
            self.st_lbl.configure(text=self.st_text)
            self.st_text = None
        if self.wb_text:
            self.wb_lbl.configure(text=self.wb_text)
            self.wb_text = None
        if self.link.ser and self.jobs.empty() and not getattr(self, "polling", False):
            self.polling = True
            threading.Thread(target=self._poll_status, daemon=True).start()
        self.after(2000, self._status_tick)

    def _poll_status(self):
        try:
            r = self.link.cmd("ST", quiet=True)
            p = r.split()[1:] if r and r.startswith("=ST") else []
            if len(p) >= 9:
                self.st_text = (f"AE {'on' if p[0] == '1' else 'off'}  target {p[1]}  band {p[2]}  luma now {p[3]}\n"
                                f"sensor analog gain {p[4]}  digital gain {p[5]}")
            # front end statistics and the gains it applied to the last frame
            s = self.link.rm(FE + 0x24, 7) if self.link.bulk else []
            if len(s) == 7 and None not in s and s[3]:
                mean = [s[0] * 4 / s[3], s[1] * 2 / s[3], s[2] * 4 / s[3]]   # R:G:B pixels 1:2:1
                self.wb_text = (f"gains in use:  R {s[4] / 1024:.3f}   G {s[5] / 1024:.3f}   B {s[6] / 1024:.3f}\n"
                                f"scene means (RAW10, before gains):  R {mean[0]:.0f}  G {mean[1]:.0f}  B {mean[2]:.0f}")
        except Exception as e:
            self._log_async(f"status poll error: {e}")
        finally:
            self.polling = False

    def _quit(self):
        self.link.close()
        self.destroy()


if __name__ == "__main__":
    import os
    import sys
    import traceback

    errlog = os.path.join(os.path.dirname(os.path.abspath(__file__)), "isp_dashboard_error.log")

    def _report(*exc):
        text = "".join(traceback.format_exception(*exc))
        with open(errlog, "a") as fh:
            fh.write(time.strftime("%H:%M:%S ") + text + "\n")
        print(text, file=sys.stderr)

    sys.excepthook = _report
    threading.excepthook = lambda a: _report(a.exc_type, a.exc_value, a.exc_traceback)
    app = Dashboard()
    app.report_callback_exception = lambda *exc: (_report(*exc), app._log_async(f"error: {exc[1]}"))
    app.mainloop()
