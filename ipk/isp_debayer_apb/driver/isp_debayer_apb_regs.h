#ifndef ISP_DEBAYER_APB_REGS_H_
#define ISP_DEBAYER_APB_REGS_H_
/* register offsets of isp_debayer_apb 1.0.0 (APB, 32 bit) */
#define ISP_DEBAYER_VERSION   0x00u  /* RO: 0x00010000 */
#define ISP_DEBAYER_CTRL      0x04u  /* RW: bit0 ENABLE (reset 1) */
#define ISP_DEBAYER_PATTERN   0x08u  /* RW: [1:0] 0 RGGB, 1 GRBG, 2 GBRG, 3 BGGR */
#define ISP_DEBAYER_STATUS    0x0Cu  /* RO: [15:0] frame counter, [16] line buffer overflow */
#define ISP_DEBAYER_WIDTH     0x10u  /* RO: [15:0] pixel pairs per line */

#define ISP_DEBAYER_CTRL_ENABLE   (1u << 0)
#define ISP_DEBAYER_ST_OVERFLOW   (1u << 16)

#define ISP_DEBAYER_PAT_RGGB  0u
#define ISP_DEBAYER_PAT_GRBG  1u
#define ISP_DEBAYER_PAT_GBRG  2u
#define ISP_DEBAYER_PAT_BGGR  3u
#endif
