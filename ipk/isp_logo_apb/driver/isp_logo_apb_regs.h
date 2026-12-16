#ifndef ISP_LOGO_APB_REGS_H
#define ISP_LOGO_APB_REGS_H
#define ISP_LOGO_VERSION   0x00u
#define ISP_LOGO_CTRL      0x04u   /* bit0 enable, bits2:1 corner, bit3 mirror, bit4 flip */
#define ISP_LOGO_MARGIN    0x08u   /* [11:0] X, [27:16] Y */
#define ISP_LOGO_COLOR1    0x0Cu   /* 0xRRGGBB */
#define ISP_LOGO_COLOR2    0x10u
#define ISP_LOGO_COLOR3    0x14u
#define ISP_LOGO_ALPHA     0x18u   /* 0..256 */
#define ISP_LOGO_SIZE      0x1Cu
#define ISP_LOGO_FRAME     0x20u
#define ISP_LOGO_CORNER_TL 0u
#define ISP_LOGO_CORNER_TR 1u
#define ISP_LOGO_CORNER_BL 2u
#define ISP_LOGO_CORNER_BR 3u
#endif
