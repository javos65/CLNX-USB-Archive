#ifndef ISP_GAMMA_APB_REGS_H_
#define ISP_GAMMA_APB_REGS_H_
/* Register offsets of isp_gamma_apb (bytes from the base address). */
#define ISP_GAMMA_VERSION            0x00u   /* RO Version 0x00050000 */
#define ISP_GAMMA_CTRL               0x04u   /* RW bit0 ENABLE (reset 1), bit8 BUSY read-only */
#define ISP_GAMMA_LUT_SEL            0x08u   /* RW Table: 0 R, 1 G, 2 B, 3 all */
#define ISP_GAMMA_LUT_INDEX          0x0Cu   /* RW Table entry for LUT_DATA */
#define ISP_GAMMA_LUT_DATA           0x10u   /* RW Write entry (index auto-increments) / read entry */
#define ISP_GAMMA_RESTORE            0x14u   /* WO Write 1: reload the sRGB curve */
#define ISP_GAMMA_CTRL_ENABLE              0x1u
#define ISP_GAMMA_CTRL_BUSY                0x100u
#define ISP_GAMMA_SEL_R                    0u
#define ISP_GAMMA_SEL_G                    1u
#define ISP_GAMMA_SEL_B                    2u
#define ISP_GAMMA_SEL_ALL                  3u
#endif
