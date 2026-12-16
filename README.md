# CLNX-USB Archive

**CrossLinkU-NX USB 3 UVC camera with a custom image signal processor (ISP)**

A complete USB Video Class (UVC) webcam built on the Lattice CrossLinkU-NX evaluation board. An IMX219 camera module streams RAW10 video over MIPI CSI-2. Six custom ISP blocks in the FPGA turn it into 1080p30 YUY2 video, which a PC receives over USB 3 as a standard webcam. No driver installation is needed.

![CrossLinkU-NX evaluation board with IMX219 camera module](images/CLNXU_Demoboard.jpg)

---

## Contents

- [Features](#features)
- [Hardware](#hardware)
- [System architecture](#system-architecture)
- [ISP pipeline](#isp-pipeline)
- [Firmware and control](#firmware-and-control)
- [ISP tuning dashboard](#isp-tuning-dashboard)
- [Repository layout](#repository-layout)
- [Getting started](#getting-started)
- [Implementation results](#implementation-results)
- [Documentation](#documentation)
- [License](#license)

---

## Features

- 1920 x 1080 at 30 fps, YUY2 (YUV 4:2:2), UVC 1.1 over USB 3 SuperSpeed
- IMX219 8 MP sensor (Raspberry Pi Camera Module v2), 2-lane MIPI CSI-2, RAW10
- Six-stage custom ISP, processing two pixels per clock at 72 MHz:
  - RAW front end: black level, digital gain, white balance, statistics, hardware auto white balance
  - Demosaic (debayer), colour correction matrix, gamma, logo overlay and colour space conversion
- RISC-V soft processor (Lattice Propel) with firmware for:
  - USB enumeration
  - sensor control over I2C
  - auto exposure
  - ISP register access
- Every ISP block is an APB peripheral; settings take effect at the start of the next frame, so a frame never mixes two settings
- PC tuning dashboard (Python) over UART, with live read-back and *Save settings*. Saved values are compiled into the firmware as start-up defaults.
- Every ISP block is delivered as an installable Propel IP package (`.ipk`), including the RTL, the bare-metal driver and the documentation

![Live 1080p stream in the Windows Camera app, next to the ISP tuning dashboard](images/Example_streaming.jpg)

---

## Hardware

| Item | Details |
|---|---|
| FPGA | Lattice CrossLinkU-NX, LIFCL-33U-7CTG104C |
| Board | CrossLinkU-NX Evaluation Board (see `CLNXU documentation/`) |
| Sensor | Sony IMX219 (Raspberry Pi Camera Module v2), I2C address 0x10 |
| Clock | 60 MHz on-board oscillator; the PLL generates 60 MHz and the 72 MHz pixel clock |
| Configuration flash | W25Q512 SPI flash |
| Host link | USB 3 (USB-C) for video; USB serial (115200 baud) for debug and tuning |

---

## System architecture

The design builds on the Lattice CrossLinkU-NX USB Video Class reference design (FPGA-RD-02306) and keeps its layout. The reference design's video blocks are replaced by a custom ISP in the Propel SoC. The RISC-V controls the ISP through a second APB bus (`apb1`).

![System block diagram](images/system_block_diagram.png)

**Video path (from the sensor to the host):**

1. **Sensor:** the IMX219 sends RAW10 video over 2-lane MIPI CSI-2.
2. **Receive:** `rx_dphy` receives the stream. `mipi_rx_dphy_with_parser` decodes the CSI-2 packets and converts bytes to pixels (2 pixels per clock).
3. **ISP:** the stream passes through `isp_rawfe`, `isp_debayer`, `isp_ccm`, `isp_gamma`, `isp_logo` and `isp_csc`.
4. **UVC packing:** `mipicsi_to_usb_mngr_top` adds the UVC header and fills the IEBM FIFO.
5. **USB:** the USB23 AXI bridge and the USB23 hard IP send the video to the host.

**Control path:** the RISC-V sends register writes to the ISP through these blocks:

1. `cpu0` (the RISC-V processor)
2. `ahbl0` (AHB-Lite interconnect)
3. `ahbl2apb1` (AHB-Lite to APB bridge)
4. `apb1` (APB interconnect)
5. the six ISP registers, at 0x52000 to 0x53FFF

The UART, the I2C controller and the GPIOs are on `apb0`.

---

## ISP pipeline

![ISP video stream and APB control bus](images/isp_pipeline.png)

| # | Instance | Function | APB base | Main settings |
|---|---|---|---|---|
| 1 | `isp_rawfe` | RAW front end | `0x52C00` | Black level, digital gain, WB gains, Bayer statistics, hardware grey-world AWB |
| 2 | `isp_debayer` | Demosaic | `0x52000` | Bilinear 3x3, selectable Bayer order (RGGB / GRBG / GBRG / BGGR) |
| 3 | `isp_ccm` | Colour correction | `0x52400` | 3x3 matrix + offsets, Q2.10 coefficients, saturating |
| 4 | `isp_gamma` | Gamma | `0x52800` | Three 256-entry LUTs (R, G, B), sRGB default, read-back |
| 5 | `isp_logo` | Logo overlay | `0x53400` | 256 x 42 bitmap at 2 bits per pixel; corner, margin, mirror / flip; palette and alpha |
| 6 | `isp_csc` | Colour space conversion | `0x53000` | RGB888 to YUY2, BT.601 / BT.709 presets, U/V swap |

The stream between the blocks is AXI4-Stream style, with two pixels per clock and `tuser = {eof, line valid, sof}`. Every block has a `VERSION` register at offset `0x00`.

### Propel IP packages

The [`ipk/`](ipk) folder holds one installable Propel IP package per ISP block:

| Package | Contents |
|---|---|
| `custom_isp_rawfe_apb_1.0.0.ipk` | RAW front end |
| `custom_isp_debayer_apb_1.0.1.ipk` | Demosaic |
| `custom_isp_ccm_apb_1.0.1.ipk` | Colour correction matrix |
| `custom_isp_gamma_apb_1.0.0.ipk` | Gamma LUT |
| `custom_isp_logo_apb_1.0.0.ipk` | Logo overlay |
| `custom_isp_csc_apb_1.0.0.ipk` | Colour space converter |

Each package contains:
- `rtl/`: SystemVerilog source
- `driver/`: C BSP driver (`<ip>.c`, `<ip>.h`, `<ip>_regs.h`)
- `doc/introduction.html`: function description, register map, driver API and a short example
- a self-checking testbench

To install a package, open Propel Builder, choose *IP Catalog*, then *Install from file*, and select the `.ipk`.

---

## Firmware and control

The RISC-V firmware runs from on-chip memory and performs these steps:

1. Initialises the UART, the I2C controller and the USB23 core, then enumerates as a UVC device with one YUY2 1920 x 1080 format.
2. On each stream start, loads the IMX219 register table, then re-applies the saved sensor set-up (exposure, gain, orientation).
3. Runs `isp_init()`:
   - checks the versions of all ISP blocks
   - writes the defaults
   - applies the values saved in `cam_settings.h`
4. Runs auto exposure in software and auto white balance in hardware (`isp_rawfe`). Both can be switched off from the dashboard.
5. Serves a debug command interface on the UART. Writes are limited to the ISP address window. The commands are:

| Command | Meaning |
|---|---|
| `?` | Help |
| `R` / `W` | Read / write a 32-bit register |
| `RM` / `WM` | Read / write several registers |
| `SR` / `SW` | Read / write a sensor (I2C) register |
| `AE` / `AWB` | Auto exposure / auto white balance on or off |
| `ST` | Status |

---

## ISP tuning dashboard

`tools/isp_dashboard.py` (in the project archive) is a Tkinter application that connects to the board's serial port. It has one tab per ISP block:

- Exposure
- White balance
- Front end
- Sensor
- Debayer / enables
- CCM
- Gamma (editable curve)
- CSC
- Logo
- Raw registers

When it connects, it reads the current values back from the board. **Save settings** writes `cam_settings.h`; after a firmware rebuild, those values become the start-up defaults.

```powershell
pip install pyserial
python tools\isp_dashboard.py
```

---

## Repository layout

```
CLNX-USB Archive/
├── README.md
├── LICENSE
├── bitstream/                   Ready-to-program bitstream (latest build)
├── images/                      Photos and diagrams used in this README
├── CLNXU documentation/         Board user guide, device datasheet, UVC reference design,
│                                IMX219 datasheet and driver reference
├── ipk/                         Propel IP packages for the six ISP blocks
│   └── isp_<name>_apb/          .ipk, rtl/, driver/, doc/, testbench/
└── projects/
    ├── CLU33_USB_REF.zip        Complete Radiant + Propel workspace (RTL, SoC, firmware, tools)
    ├── CLNXU_UVC_design_report.pdf   Design report: block diagrams, ISP set-up, USB control, results
    └── CLNXU_UVC_prompt.md      Single prompt that describes how to rebuild the project
```

---

## Getting started

### Requirements

- Lattice Radiant 2025.x and Lattice Propel 2025.x
- CrossLinkU-NX Evaluation Board and an IMX219 camera module
- A PC with a USB 3 port (Windows or Linux; the camera is a standard UVC device)

### Program the board

1. Connect the board over USB and open Radiant Programmer.
2. Program [`bitstream/mipi_uvc_nx33u_revB_bd_u23axibridge_impl_1.bit`](bitstream/mipi_uvc_nx33u_revB_bd_u23axibridge_impl_1.bit) (device LIFCL-33U):
   - **SRAM** for a quick test, or
   - **SPI flash** (W25Q512 profile) for a permanent install.
3. Reconnect USB. The board enumerates as a USB camera.
4. Open any camera application (for example the Windows Camera app, PotPlayer or VLC) and select 1920 x 1080 YUY2.

### Rebuild from source

1. Extract `projects/CLU33_USB_REF.zip` to `C:\lscc\workspace\` (the project paths expect that location).
2. Open `clu33_uvc/u23_lifclu_nx33_prpl_bldr` in Propel Builder and generate the SoC.
3. Build the firmware in Propel SDK (`clu33_uvc/software/RDFW_UVC`). Convert the binary to `sysmem0` memory initialisation.
4. Open `clu33_uvc/clu33_uvc.rdf` in Radiant and run the full flow up to the bitstream.

---

## Implementation results

| Resource | Used | Available | Utilisation |
|---|---|---|---|
| LUT4 | 15,913 | 27,648 | 58 % |
| Registers | 9,606 | 27,648 | 35 % |
| EBR | 33 | 64 | 52 % |
| LRAM | 4 | 5 | 80 % |
| MULT18 | 53 | 64 | 83 % |

Timing closes at all three corners (0 failing endpoints), with 96.65 % constraint coverage.

---

## Documentation

| Document | Location |
|---|---|
| Design report | [`projects/CLNXU_UVC_design_report.pdf`](projects/CLNXU_UVC_design_report.pdf) |
| CrossLinkU-NX USB Video Class reference design (FPGA-RD-02306) | [`CLNXU documentation/`](CLNXU%20documentation) |
| CrossLinkU-NX Evaluation Board user guide (FPGA-EB-02072) | [`CLNXU documentation/`](CLNXU%20documentation) |
| CrossLink-NX-33 / CrossLinkU-NX datasheet (FPGA-DS-02104) | [`CLNXU documentation/`](CLNXU%20documentation) |
| IMX219 datasheet | [`CLNXU documentation/`](CLNXU%20documentation) |
| Per-IP documentation | `ipk/isp_<name>_apb/doc/introduction.html` |

---

## License

This repository is released under the MIT License; see [LICENSE](LICENSE). Third-party documents in `CLNXU documentation/` remain the property of their respective owners and are covered by their own terms. Lattice IP cores used in the design are subject to the Lattice IP license agreement.
