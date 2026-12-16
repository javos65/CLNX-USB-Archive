#include "isp_debayer_apb.h"

uint8_t isp_debayer_apb_init(struct isp_debayer_apb_instance *this_inst, uint32_t base_addr)
{
    if (!this_inst) return 1;
    this_inst->base_address = base_addr;
    return 0;
}
uint32_t isp_debayer_apb_read(struct isp_debayer_apb_instance *this_inst, uint32_t offset)
{
    return *(volatile uint32_t *)(this_inst->base_address + offset);
}
void isp_debayer_apb_write(struct isp_debayer_apb_instance *this_inst, uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(this_inst->base_address + offset) = value;
}
uint32_t isp_debayer_apb_get_version(struct isp_debayer_apb_instance *this_inst) { return isp_debayer_apb_read(this_inst, ISP_DEBAYER_VERSION); }
void isp_debayer_apb_enable(struct isp_debayer_apb_instance *this_inst, uint8_t on)
{
    isp_debayer_apb_write(this_inst, ISP_DEBAYER_CTRL, on ? ISP_DEBAYER_CTRL_ENABLE : 0u);
}
void isp_debayer_apb_set_pattern(struct isp_debayer_apb_instance *this_inst, uint32_t pattern)
{
    isp_debayer_apb_write(this_inst, ISP_DEBAYER_PATTERN, pattern & 3u);
}
uint32_t isp_debayer_apb_get_frame_count(struct isp_debayer_apb_instance *this_inst)
{
    return isp_debayer_apb_read(this_inst, ISP_DEBAYER_STATUS) & 0xFFFFu;
}
uint8_t isp_debayer_apb_overflow(struct isp_debayer_apb_instance *this_inst)
{
    return (isp_debayer_apb_read(this_inst, ISP_DEBAYER_STATUS) & ISP_DEBAYER_ST_OVERFLOW) ? 1u : 0u;
}
uint32_t isp_debayer_apb_get_width(struct isp_debayer_apb_instance *this_inst)
{
    return (isp_debayer_apb_read(this_inst, ISP_DEBAYER_WIDTH) & 0xFFFFu) * 2u;
}
