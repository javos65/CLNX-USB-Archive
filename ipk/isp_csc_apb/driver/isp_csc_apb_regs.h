#ifndef ISP_CSC_APB_REGS_H_
#define ISP_CSC_APB_REGS_H_
/* Register offsets of isp_csc_apb (bytes from the base address). */
#define ISP_CSC_VERSION                  0x00u   /* RO Version 0x00060000 */
#define ISP_CSC_CTRL                     0x04u   /* RW bit0 ENABLE (reset 1), bit1 AVG chroma of the pixel pair (reset 1), bit2 SWAP_UV (reset 0) */
#define ISP_CSC_CY0                      0x08u   /* RW Y coefficient for R, signed Q2.10 [11:0] */
#define ISP_CSC_CY1                      0x0Cu   /* RW Y coefficient for G, signed Q2.10 */
#define ISP_CSC_CY2                      0x10u   /* RW Y coefficient for B, signed Q2.10 */
#define ISP_CSC_CU0                      0x14u   /* RW U (Cb) coefficient for R, signed Q2.10 */
#define ISP_CSC_CU1                      0x18u   /* RW U (Cb) coefficient for G, signed Q2.10 */
#define ISP_CSC_CU2                      0x1Cu   /* RW U (Cb) coefficient for B, signed Q2.10 */
#define ISP_CSC_CV0                      0x20u   /* RW V (Cr) coefficient for R, signed Q2.10 */
#define ISP_CSC_CV1                      0x24u   /* RW V (Cr) coefficient for G, signed Q2.10 */
#define ISP_CSC_CV2                      0x28u   /* RW V (Cr) coefficient for B, signed Q2.10 */
#define ISP_CSC_OFF_Y                    0x2Cu   /* RW Y offset, signed [8:0] (reset 16) */
#define ISP_CSC_OFF_U                    0x30u   /* RW U offset, signed [8:0] (reset 128) */
#define ISP_CSC_OFF_V                    0x34u   /* RW V offset, signed [8:0] (reset 128) */
#define ISP_CSC_FRAMES                   0x38u   /* RO Frames converted [15:0] */
#define ISP_CSC_CTRL_ENABLE              0x1u
#define ISP_CSC_CTRL_AVG                 0x2u
#define ISP_CSC_CTRL_SWAP_UV             0x4u
#define ISP_CSC_ONE                      1024  /* Q2.10 1.0 */
#endif
