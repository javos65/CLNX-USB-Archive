#ifndef ISP_GAMMA_APB_H_
#define ISP_GAMMA_APB_H_
#include <stdint.h>
#include "isp_gamma_apb_regs.h"

/* ISP gamma / tone mapping: one 256 entry table per colour. The tables load the
 * sRGB curve by themselves after reset; these calls only change them. */
struct isp_gamma_apb_instance { uint32_t base_address; };

uint8_t  isp_gamma_apb_init(struct isp_gamma_apb_instance *this_inst, uint32_t base_addr);
uint32_t isp_gamma_apb_read(struct isp_gamma_apb_instance *this_inst, uint32_t offset);
void     isp_gamma_apb_write(struct isp_gamma_apb_instance *this_inst, uint32_t offset, uint32_t value);
uint32_t isp_gamma_apb_get_version(struct isp_gamma_apb_instance *this_inst);
void     isp_gamma_apb_enable(struct isp_gamma_apb_instance *this_inst, uint8_t enable);
uint8_t  isp_gamma_apb_busy(struct isp_gamma_apb_instance *this_inst);
/* sel: ISP_GAMMA_SEL_R / _G / _B / _ALL; writes 256 entries */
void     isp_gamma_apb_load_table(struct isp_gamma_apb_instance *this_inst, uint32_t sel, const uint8_t table[256]);
uint8_t  isp_gamma_apb_read_entry(struct isp_gamma_apb_instance *this_inst, uint32_t sel, uint32_t index);
void     isp_gamma_apb_restore_srgb(struct isp_gamma_apb_instance *this_inst);
#endif
