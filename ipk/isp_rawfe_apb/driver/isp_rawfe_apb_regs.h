#ifndef ISP_RAWFE_APB_REGS_H_
#define ISP_RAWFE_APB_REGS_H_
/* Register offsets of isp_rawfe_apb (bytes from the base address). */
#define ISP_RAWFE_VERSION            0x00u   /* RO Version 0x00040000 */
#define ISP_RAWFE_CTRL               0x04u   /* RW bit0 ENABLE, bit1 AWB AUTO (reset 3) */
#define ISP_RAWFE_PATTERN            0x08u   /* RW Bayer red position: 0 RGGB 1 GRBG 2 GBRG 3 BGGR (reset 2) */
#define ISP_RAWFE_BLACK              0x0Cu   /* RW Black level, RAW10 codes (reset 64) */
#define ISP_RAWFE_DGAIN              0x10u   /* RW Digital gain Q4.8, 256 = 1.0 */
#define ISP_RAWFE_WB_R               0x14u   /* RW Manual WB gain R Q2.10, 1024 = 1.0 */
#define ISP_RAWFE_WB_G               0x18u   /* RW Manual WB gain G Q2.10 */
#define ISP_RAWFE_WB_B               0x1Cu   /* RW Manual WB gain B Q2.10 */
#define ISP_RAWFE_STATUS             0x20u   /* RO bits15:0 frames with complete statistics */
#define ISP_RAWFE_SUM_R              0x24u   /* RO Sum of R after black level, last frame */
#define ISP_RAWFE_SUM_G              0x28u   /* RO Sum of G after black level, last frame */
#define ISP_RAWFE_SUM_B              0x2Cu   /* RO Sum of B after black level, last frame */
#define ISP_RAWFE_PIXCNT             0x30u   /* RO Active pixels of last frame */
#define ISP_RAWFE_CUR_R              0x34u   /* RO WB gain R applied to last frame */
#define ISP_RAWFE_CUR_G              0x38u   /* RO WB gain G applied to last frame */
#define ISP_RAWFE_CUR_B              0x3Cu   /* RO WB gain B applied to last frame */
#define ISP_RAWFE_CTRL_ENABLE              0x1u
#define ISP_RAWFE_CTRL_AUTO                0x2u
#define ISP_RAWFE_ONE                      1024u
#define ISP_RAWFE_DGAIN_ONE                256u
#endif
