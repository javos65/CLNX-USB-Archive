#ifndef ISP_LOGO_APB_H
#define ISP_LOGO_APB_H
#include <stdint.h>
struct isp_logo_apb_instance { uint32_t base; };
void     isp_logo_apb_init(struct isp_logo_apb_instance *this_inst, uint32_t base);
void     isp_logo_apb_set(struct isp_logo_apb_instance *this_inst, uint8_t enable, uint8_t corner,
                          uint8_t mirror, uint8_t flip);
void     isp_logo_apb_set_margin(struct isp_logo_apb_instance *this_inst, uint16_t x, uint16_t y);
void     isp_logo_apb_set_color(struct isp_logo_apb_instance *this_inst, uint8_t n, uint32_t rgb);
void     isp_logo_apb_set_alpha(struct isp_logo_apb_instance *this_inst, uint16_t alpha);
uint32_t isp_logo_apb_get_version(struct isp_logo_apb_instance *this_inst);
uint32_t isp_logo_apb_read(struct isp_logo_apb_instance *this_inst, uint32_t offset);
void     isp_logo_apb_write(struct isp_logo_apb_instance *this_inst, uint32_t offset, uint32_t value);
/* Logo bitmap size (fixed at synthesis) and the size of the last video frame,
 * as measured by the block (used for the right and bottom corners). */
void     isp_logo_apb_get_size(struct isp_logo_apb_instance *this_inst, uint16_t *width, uint16_t *height);
void     isp_logo_apb_get_frame(struct isp_logo_apb_instance *this_inst, uint16_t *pixels, uint16_t *lines);
#endif
