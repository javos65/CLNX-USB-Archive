#ifndef ISP_CCM_APB_REGS_H_
#define ISP_CCM_APB_REGS_H_
/* register offsets of isp_ccm_apb 1.0.0 (APB, 32 bit) */
#define ISP_CCM_VERSION   0x00u  /* RO: 0x00020000 */
#define ISP_CCM_CTRL      0x04u  /* RW: bit0 ENABLE (reset 1) */
#define ISP_CCM_M00       0x08u  /* RW: 9 coefficients row-major, 0x08..0x28, signed 13 bit, 1024 = 1.0 */
#define ISP_CCM_OFF_R     0x2Cu  /* RW: signed 9 bit */
#define ISP_CCM_OFF_G     0x30u
#define ISP_CCM_OFF_B     0x34u
#define ISP_CCM_CTRL_ENABLE (1u << 0)
#define ISP_CCM_ONE         1024
#endif
