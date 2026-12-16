#include "isp_logo_apb.h"
#include "isp_logo_apb_regs.h"
#define LOGO_REG(i, off) (*(volatile uint32_t *)((i)->base + (off)))
void isp_logo_apb_init(struct isp_logo_apb_instance *this_inst, uint32_t base) { this_inst->base = base; }
void isp_logo_apb_set(struct isp_logo_apb_instance *this_inst, uint8_t enable, uint8_t corner,
                      uint8_t mirror, uint8_t flip)
{
    LOGO_REG(this_inst, ISP_LOGO_CTRL) = (enable ? 1u : 0u) | ((uint32_t)(corner & 3u) << 1) |
                                         (mirror ? 8u : 0u) | (flip ? 16u : 0u);
}
void isp_logo_apb_set_margin(struct isp_logo_apb_instance *this_inst, uint16_t x, uint16_t y)
{
    LOGO_REG(this_inst, ISP_LOGO_MARGIN) = (x & 0xFFEu) | ((uint32_t)(y & 0xFFFu) << 16);
}
void isp_logo_apb_set_color(struct isp_logo_apb_instance *this_inst, uint8_t n, uint32_t rgb)
{
    if (n >= 1u && n <= 3u) LOGO_REG(this_inst, ISP_LOGO_COLOR1 + 4u * (n - 1u)) = rgb & 0xFFFFFFu;
}
void isp_logo_apb_set_alpha(struct isp_logo_apb_instance *this_inst, uint16_t alpha)
{
    LOGO_REG(this_inst, ISP_LOGO_ALPHA) = alpha > 256u ? 256u : alpha;
}
uint32_t isp_logo_apb_get_version(struct isp_logo_apb_instance *this_inst) { return LOGO_REG(this_inst, ISP_LOGO_VERSION); }
uint32_t isp_logo_apb_read(struct isp_logo_apb_instance *this_inst, uint32_t offset) { return LOGO_REG(this_inst, offset); }
void isp_logo_apb_write(struct isp_logo_apb_instance *this_inst, uint32_t offset, uint32_t value) { LOGO_REG(this_inst, offset) = value; }
void isp_logo_apb_get_size(struct isp_logo_apb_instance *this_inst, uint16_t *width, uint16_t *height)
{
    uint32_t v = LOGO_REG(this_inst, ISP_LOGO_SIZE);   /* {height[31:16], width[15:0]} */
    *width = (uint16_t)(v & 0xFFFFu);
    *height = (uint16_t)(v >> 16);
}
void isp_logo_apb_get_frame(struct isp_logo_apb_instance *this_inst, uint16_t *pixels, uint16_t *lines)
{
    uint32_t v = LOGO_REG(this_inst, ISP_LOGO_FRAME);  /* {lines[31:16], pixels[15:0]} */
    *pixels = (uint16_t)(v & 0xFFFFu);
    *lines = (uint16_t)(v >> 16);
}
