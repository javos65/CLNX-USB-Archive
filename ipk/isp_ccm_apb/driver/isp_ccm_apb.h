#ifndef ISP_CCM_APB_H_
#define ISP_CCM_APB_H_
#include <stdint.h>
#include "isp_ccm_apb_regs.h"

struct isp_ccm_apb_instance { uint32_t base_address; };

uint8_t  isp_ccm_apb_init(struct isp_ccm_apb_instance *this_inst, uint32_t base_addr);
uint32_t isp_ccm_apb_read(struct isp_ccm_apb_instance *this_inst, uint32_t offset);
void     isp_ccm_apb_write(struct isp_ccm_apb_instance *this_inst, uint32_t offset, uint32_t value);
uint32_t isp_ccm_apb_get_version(struct isp_ccm_apb_instance *this_inst);
void     isp_ccm_apb_enable(struct isp_ccm_apb_instance *this_inst, uint8_t on);
/* m[9] row-major, Q2.10 (1024 = 1.0); off[3] in 8 bit LSB. Applied at the next frame start. */
void     isp_ccm_apb_set_matrix(struct isp_ccm_apb_instance *this_inst, const int16_t m[9], const int16_t off[3]);
void     isp_ccm_apb_set_identity(struct isp_ccm_apb_instance *this_inst);
#endif
