# One-prompt build: CLU33 UVC camera with RAW10 ISP

Copy everything below the line into a new Claude Code session. Run it in a session that has the Lattice
MCP servers (`lattice-prompt`, `lattice-radiant-mcp`) and Radiant 2026.1.1 with Propel 2026.1 installed.

---

## Goal

Build a USB Video Class (UVC) camera on the CrossLinkU-NX evaluation board (LIFCL-33U-7CTG104C,
speed grade 7, 1.0 V). A Raspberry Pi Camera V2 (Sony IMX219) is the sensor. Video is 1080p30 YUY2
over USB 3.

Start from Lattice reference design FPGA-RD-02306 (CrossLinkU-NX USB Video Class Reference Design;
the PDF is in `doc\`). Add a RAW10 image signal processor (ISP) as six custom Propel IP blocks. Add a
RISC-V firmware that controls the ISP, a Python tuning dashboard over UART, and start-up settings
saved from the dashboard.

The result must:
- build in Radiant with timing met in all corners
- run from SRAM, and from SPI flash when I ask
- show a correct, unmirrored, colour-balanced picture in the Windows Camera app

## Working rules (follow them strictly)

- **Workspace:** create every file inside `C:\lscc\workspace\CLU33_USB_REF` only. The Radiant project is
  `clu33_uvc\`, new IP goes to `Custom_IP\<ip>\`, and tools go to `tools\`.
- **Lessons:** read `LESSONS_LEARNED.md` in the workspace first, and append new lessons to it.
- **Consoles:** never open many console windows. Batch shell commands into one call.
  - Never use the `firmware_compile` / `firmware_compile_detached` tools.
  - Build the firmware with `tools\build_fw.ps1` (one call), then run `bin2mem` on
    `Debug\RDFW_UVC_sysmem0.bin` to make `Debug\RDFW_UVC_sysmem0.mem`.
- **Generated files:** never hand-edit generated files (Propel `lib\`, `_des.v`). Change the source IP
  or the Propel script, then regenerate.
- **Read-only:** treat everything outside the workspace as read-only. The one exception is the local IP
  catalogue `C:\Users\<user>\PropelIPLocal`, where each custom IP is installed as
  `custom_module_<ip>_1.0.0`.
- **Gates:** `validate_topology` and `validate_timing` are hard gates. Never call a build done before
  `validate_timing` passes.
- **Programming:** SRAM programming is always allowed. Write the flash only when I ask.
- **UART:** no periodic prints on the UART (no AWB or AE logging).

## Hardware facts

- **Sensor:** IMX219 on MIPI CSI-2, 2 lanes, RAW10. I2C address 0x10.
  - Orientation register 0x0172: bit0 H mirror, bit1 V flip.
  - Bayer order = (vflip << 1) | hflip: 0 RGGB, 1 GRBG, 2 GBRG, 3 BGGR.
  - With H mirror + V flip (0x03) the picture is correct in the Windows Camera app, and the order is BGGR.
- **MIPI RX:** `rx_dphy_wo_parser`. Declare the byte clock explicitly in the PDC:
  `create_generated_clock -name {rx_dphy_clk_byte_hs}` on `.../u_eclkdiv.ECLKDIV_inst/DIVOUT`,
  divide_by 4.
- **Flash:** Winbond W25Q512NW. Program it with the W25Q512JV profile (JTAG2SPI) using
  `clu33_uvc\source\impl_1_flash.xcf`, which has absolute paths.
- **UART:** debug UART to the PC on COM21, 115200 8N1.

## SoC (Propel, project `u23_lifclu_nx33_prpl_bldr`)

Keep the reference SoC unchanged:
- `cpu0_inst` RISC-V
- `sysmem0_inst` (LRAM, 32K x 32, 2 AHB-Lite ports)
- `ahbl0_inst`
- `ahbl2apb0_inst` / `apb0_inst`: `uart0`, I2C controller `lsc_i2cc`, GPIOs
- USB23 UVC path and FIFOs

Add the ISP control bus:
- an AHB-Lite to APB bridge `ahbl2apb1`
- an APB interconnect `apb1_inst` (1.5.0) with 6 slaves, 0x400 apart, from 0x52000

sysmem0 rules:
- Always reconfigure it with the full parameter list and meta_vlnv
  `latticesemi.com:ip:system_memory:2.6.0`:
  `INIT_MEM:true, INIT_CHK:hex, INIT_FILE_IN:<abs path to RDFW_UVC_sysmem0.mem>, ACCESS_TYPE_S0:R/W,
  ADDR_DEPTH:32768, ARBITER_EN:False, BYTE_ENABLE_S0:True, BYTE_ENABLE_S1:True, DATA_STREAMER_EN:False,
  DATA_WIDTH:32, ECC_ENABLE:False, INTERFACE:AHBL, MEMORY_TYPE:LRAM, PORT_COUNT:2, READ_PIPELINE_S0:False,
  READ_PIPELINE_S1:False, REGMODE_S0:True, REGMODE_S1:True, UNALIGNED_ACCESS_EN_S0:False,
  UNALIGNED_ACCESS_EN_S1:False`.
- After every Propel run, check with `check_memory_init_applied`.

Propel script rule: the design script is incremental.
- After a structural change has been applied once, remove those lines from the live
  `_des_create.tcl` (keep only the sysmem config and replace lines).
- Otherwise the next firmware reload replays the change and fails, for example with
  "Ports are not connected to the same net".

## The ISP chain (stream order)

```
IMX219 -> MIPI RX -> isp_rawfe -> isp_debayer -> isp_ccm -> isp_gamma -> isp_logo -> isp_csc -> UVC FIFO -> USB
```

Common rules for all six blocks:
- **Location:** Verilog/SystemVerilog in `Custom_IP\<ip>_apb\`.
- **APB slave:** `APB_S0`, PADDR[7:0], zero wait states. Register 0x00 is VERSION.
- **Clocks:** PCLK for APB, `pix_clk` / `pix_rst_n` for video.
- **Stream:** AXI4-Stream style, two pixels per beat. tuser = {eof, line valid, sof}. A beat is a pixel
  pair when tvalid and tuser[1] are 1. There is one extra beat per line with tvalid 1, tuser 0 and
  tlast 1.
  - Do not use tlast as a line marker. Detect a line as one run of active beats.
  - Never stall the input (tready = 1). Delay the sideband with the data.
- **Register take-over:** register writes are taken over into the pixel domain at start of frame.
- **conn_mod:** in `metadata.xml`, `conn_mod` must be the RTL module name, otherwise Propel generates an
  empty wrapper and the CPU hangs on PREADY.
  - After each generate, grep `lib\custom\module\<ip>\<ver>\rtl\<ip>.sv` for `inst ()`.
  - When a memory map changes, bump the IP version and use `sbp_upgrade_component`.
- **Testbench:** each IP has a testbench in `testbench\`. Run it with the `simulate_rtl` tool and use
  absolute paths in `filelist.f`.

### isp_rawfe_apb (0x52C00, VERSION 0x00040000)
- **Data:** in: 2 x RAW10 (20 bits); out: 2 x 8-bit Bayer (16 bits).
- **Function:** black level, digital gain, per-colour white balance gains, then RAW10 to 8 bits.
  - Per-frame statistics: R/G/B sums after black level, and the pixel count.
  - Hardware grey-world AWB: when AUTO is set, the gains for the next frame come from the previous frame.
- **Row parity:** toggle it at the end of each active run, not on tlast.
- **Registers:**
  - 0x04 CTRL: bit0 ENABLE (0 = bypass, RAW10 >> 2), bit1 AWB AUTO; reset 3
  - 0x08 PATTERN
  - 0x0C BLACK (reset 64)
  - 0x10 DGAIN Q4.8
  - 0x14/18/1C WB R/G/B Q2.10
  - 0x20 STATUS frames
  - 0x24/28/2C sums
  - 0x30 pixel count
  - 0x34/38/3C applied gains
- **Parameters:** DEFAULT_PATTERN, DEFAULT_BLACK, GAIN_MIN 256, GAIN_MAX 4095.

### isp_debayer_apb (0x52000, VERSION 0x00010000, IP version 1.0.1)
- **Function:** bilinear demosaic, 8-bit Bayer to RGB888, with two line buffers in block RAM.
- **Output format:** {B1,G1,R1,B0,G0,R0} (48 bits).
- **Registers:**
  - 0x04 CTRL enable
  - 0x08 PATTERN
  - 0x0C STATUS (frame count, bit16 overflow)
  - 0x10 WIDTH
- **Parameters:** AW 10, DEFAULT_PATTERN, DEFAULT_ENABLE.

### isp_ccm_apb (0x52400, VERSION 0x00020000, IP version 1.0.1)
- **Function:** 3x3 matrix plus offsets on RGB888. Coefficients are signed Q2.10 (1024 = 1.0); the output
  saturates.
- **Registers:**
  - 0x04 CTRL
  - 0x08..0x28 coefficients, row-major
  - 0x2C..0x34 offsets

### isp_gamma_apb (0x52800, VERSION 0x00050000)
- **Function:** three independent 256-entry LUTs (R, G, B) in block RAM. The reset content is the sRGB curve.
- **Registers:**
  - 0x04 CTRL (bit0 enable, bit8 BUSY)
  - 0x08 SEL: 0 R, 1 G, 2 B, 3 all
  - 0x0C INDEX
  - 0x10 DATA (write auto-increments the index; readable)
  - 0x14 RESTORE sRGB

### isp_logo_apb (0x53400, VERSION 0x00070000)
- **Bitmap:** the Lattice logo from `doc\Lattice_Semiconductor_logo.png`, scaled to 256 x 42 at 2 bits
  per pixel.
  - Codes: 0 transparent, 1..3 from the palette.
  - Stored in a ROM in an `initial` block, word = 2 pixels.
- **Placement:**
  - 4-stage pipeline.
  - The corner is selected by APB; the default is top left.
  - X/Y margin from the chosen corner.
  - Mirror left-right: swaps the pixel pair as well.
  - Upside down.
  - The previous frame's size is measured, for the right and bottom corners.
  - Settings are latched at sof.
- **Registers:**
  - 0x04 CTRL: bit0 enable (reset 1), [2:1] corner (0 TL, 1 TR, 2 BL, 3 BR), bit3 mirror, bit4 flip
  - 0x08 MARGIN {Y[27:16], X[11:0] even}, reset 16/16
  - 0x0C/10/14 COLOR1..3 0xRRGGBB: reset 0x000000, 0xFFE01D, 0x3C3C3C
  - 0x18 ALPHA 0..256 (reset 256)
  - 0x1C SIZE {42, 256}
  - 0x20 FRAME {lines, pixels}
- **Placement in the chain:** after gamma, before CSC.

### isp_csc_apb (0x53000, VERSION 0x00060000)
- **Function:** RGB888 to YUV 4:2:2. Output m_axis_tdata[31:0] = {V, Y1, U, Y0} (YUY2).
- **Registers:**
  - 0x04 CTRL: bit0 enable, bit1 chroma average of the pair, bit2 swap U/V; reset 3
  - 0x08..0x28 coefficients Y/U/V x R/G/B, signed Q2.10
  - 0x2C..0x34 offsets (reset 16/128/128)
  - 0x38 FRAMES
- **Driver presets:** BT.601 and BT.709, limited and full range. The default is BT.601 limited.

### Deliverables for every IP
- **Catalogue install:** each IP installed in `PropelIPLocal\custom_module_<ip>_1.0.0` with identical
  sources.
- **BSP driver** in `driver\`: `<ip>.c`, `<ip>.h`, `<ip>_regs.h`, `<ip>.xml`. Functions: init, read,
  write, get_version, plus one function per feature.
- **`doc\introduction.html`**, with these sections:
  1. purpose
  2. place in the chain
  3. ports and parameters
  4. register map
  5. driver function list
  6. a short C example
  7. known limits
  8. version history
- **Installer:** `custom_<ip>_<metadata version>.ipk`. It is a zip of `metadata.xml`,
  `bus_interface.xml`, `memory_map.xml`, `rtl/`, `driver/` and `doc/`, kept in both `Custom_IP\<ip>\`
  and the catalogue folder.

## Firmware (`clu33_uvc\software\RDFW_UVC`)

- **Stream start:** `isp_init()` runs when the UVC stream starts, and only for the IMX219. Skip it on the
  test-pattern path, so that the ISP can never block USB.
- **isp_init():**
  - Checks every block's VERSION.
  - Sets the defaults: Bayer pattern on the front end and the debayer, black level, unity gains,
    hardware AWB, CCM identity, sRGB gamma, CSC BT.601 limited / chroma average.
  - Applies the saved settings.
  - Clears a flag so that the saved sensor setup is applied again on every stream start. The sensor init
    table rewrites orientation and gains at each stream start, so applying them once after power-up
    is not enough.
- **Main loop:** `isp_awb_poll()` runs in the main loop.
  - On the first call after `isp_init()` it applies the saved sensor setup: orientation 0x0172, analogue
    and digital gain, AE and AWB settings.
  - Then every 8 frames it runs the firmware AE (target luma, band) and, if selected, the firmware
    grey-world AWB with R and B bias.
- **White balance modes:** 0 firmware auto, 1 hardware auto (the start-up default), 2 manual.
- **Debug command interface (`dbg_cmd.c`):**
  - The UART interrupt does not fire. Poll the UART RX and TX every main-loop pass inside
    `irq_save` / `irq_restore`.
  - Commands use hex arguments and reply on one line:

    | Command | Reply / action |
    |---|---|
    | `?` | `=OK ISPDBG 2` |
    | `R addr` | read a register |
    | `W addr val` | write a register |
    | `RM addr n` | read up to 16 words |
    | `WM addr step sum v..` | bulk write; checksum = (addr + step + sum of v) & 0xFFFF |
    | `SR reg` / `SW reg val` | sensor I2C read / write |
    | `AE ...` | firmware AE |
    | `AWB en br bb` | firmware AWB enable and R/B bias |
    | `ST` | `=ST ae_en tgt band luma ana dig awb_en bias_r bias_b` (decimal) |

  - Allow writes only in 0x52000..0x53FFC.
- **Saved settings (`src\uvc\cam_settings.h`):**
  - Optional file, written by the dashboard and included with `__has_include` at the top of `isp_init.c`.
  - It holds AE, sensor gains, orientation and Bayer pattern, WB mode/bias/gains, front end, CCM, the
    three gamma tables, CSC, and the logo CTRL/MARGIN/ALPHA/COLORs.
  - The firmware has built-in defaults when the file is absent.
- **Driver build:** when a driver `.c` is added to `src`, also add it to `Debug\src\uvc\subdir.mk`.
- **Binary size:** the `.bin` must fit sysmem0 (128 KB). Trim it before `bin2mem` if `.myBufBlock` (sysmem1)
  is in the image.

## Dashboard (`tools\isp_dashboard.py`, Python 3, tkinter, pyserial)

- **Connect:** a Connect button that turns green and reads "Disconnect" when connected; press it again to
  disconnect.
- **Read-back on connect:** reads back everything:
  - `ST`, `SR 172`
  - the front-end registers
  - all enables
  - the CCM and CSC matrices
  - the gamma tables at 17 knots per colour
  - the logo registers
- **Tabs:**
  - Exposure
  - White balance (firmware auto / hardware auto / manual, bias and gains)
  - Front end
  - Sensor (H mirror, V flip; these also set the Bayer pattern on the front end and the debayer)
  - Debayer / enables
  - CCM
  - Gamma: per-colour curve editor. An edit uploads automatically, and only the changed colour.
  - CSC (presets)
  - Logo (enable, corner, mirror, upside down, X/Y margin, opacity, three colour pickers)
  - Raw registers (read, write, block versions)
- **Writes:** sliders send on release. Use bulk `WM` writes where possible.
- **Save settings:** writes `cam_settings.h`. Then rebuild the firmware, run Propel (memory init) and
  rebuild Radiant.

## Build and program flow

1. **Firmware:** run `tools\build_fw.ps1`, then `bin2mem` to
   `Debug\RDFW_UVC_sysmem0.mem`.
2. **Propel:** `propel_execute_detached` + `propel_execute_wait` on the design session. Check DRC,
   then check `check_memory_init_applied`.
3. **Radiant sources:** add each new IP's `.ipx` to the RDF with `radiant_add_sources`.
   - Rdf: `clu33_uvc\mipi_uvc_nx33u_revB_bd_u23axibridge.rdf`.
   - A missing `.ipx` shows as "Could not find module isp_<x>".
4. **Radiant build:** `radiant_build_detached` + `radiant_build_wait`, then `validate_timing`.
   - Use PAR with 1 seed and 1 core.
   - Keep the IP evaluation strategy property as it is in the project.
5. **SRAM:** `radiant_program` with `clu33_uvc\source\impl_1_sram_direct.xcf` (direct JTAG, Fast
   Configuration, IOState HighZ, TCK delay 5), confirm and force.
   - The tool reports "failed" even on success. The verdict is the last line of
     `%APPDATA%\LatticeSemi\DiamondNG\programmer.log`: "Operation: successful".
   - If "Failed to Program DONE bit" appears, ask me to power-cycle the board.
6. **Flash (only when I ask):** `impl_1_flash.xcf`. Erase, program and verify take about 4 minutes.

## Acceptance

- Timing is met in all three corners. LUT use is about 58%.
- `?` on COM21 answers `=OK ISPDBG 2`.
- Every block VERSION reads back correctly.
- The Windows Camera app shows 1080p30. The picture is the right way up and not mirrored, also after
  the stream is stopped and started again.
- Hardware AWB gives a neutral white at start-up.
- The logo appears in the saved corner.
- The saved dashboard settings are active at every stream start.
- Provide a diagram of the ISP stream with the custom IP instance names and APB addresses.
