#ifndef ISP_DEBAYER_APB_H_
#define ISP_DEBAYER_APB_H_
#include <stdint.h>
#include "isp_debayer_apb_regs.h"

struct isp_debayer_apb_instance { uint32_t base_address; };

uint8_t  isp_debayer_apb_init(struct isp_debayer_apb_instance *this_inst, uint32_t base_addr);
uint32_t isp_debayer_apb_read(struct isp_debayer_apb_instance *this_inst, uint32_t offset);
void     isp_debayer_apb_write(struct isp_debayer_apb_instance *this_inst, uint32_t offset, uint32_t value);

uint32_t isp_debayer_apb_get_version(struct isp_debayer_apb_instance *this_inst);
void     isp_debayer_apb_enable(struct isp_debayer_apb_instance *this_inst, uint8_t on);
void     isp_debayer_apb_set_pattern(struct isp_debayer_apb_instance *this_inst, uint32_t pattern); /* ISP_DEBAYER_PAT_* */
uint32_t isp_debayer_apb_get_frame_count(struct isp_debayer_apb_instance *this_inst);
uint8_t  isp_debayer_apb_overflow(struct isp_debayer_apb_instance *this_inst);
uint32_t isp_debayer_apb_get_width(struct isp_debayer_apb_instance *this_inst);  /* in pixels */
#endif
