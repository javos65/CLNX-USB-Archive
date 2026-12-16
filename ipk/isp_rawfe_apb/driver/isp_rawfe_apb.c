#include "isp_rawfe_apb.h"

uint8_t isp_rawfe_apb_init(struct isp_rawfe_apb_instance *this_inst, uint32_t base_addr)
{
    if (!this_inst) return 1;
    this_inst->base_address = base_addr;
    return 0;
}
uint32_t isp_rawfe_apb_read(struct isp_rawfe_apb_instance *this_inst, uint32_t offset)
{
    return *(volatile uint32_t *)(this_inst->base_address + offset);
}
void isp_rawfe_apb_write(struct isp_rawfe_apb_instance *this_inst, uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(this_inst->base_address + offset) = value;
}
uint32_t isp_rawfe_apb_get_version(struct isp_rawfe_apb_instance *this_inst)
{
    return isp_rawfe_apb_read(this_inst, ISP_RAWFE_VERSION);
}
void isp_rawfe_apb_set_mode(struct isp_rawfe_apb_instance *this_inst, uint8_t enable, uint8_t awb_auto)
{
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_CTRL,
        (enable ? ISP_RAWFE_CTRL_ENABLE : 0u) | (awb_auto ? ISP_RAWFE_CTRL_AUTO : 0u));
}
void isp_rawfe_apb_set_pattern(struct isp_rawfe_apb_instance *this_inst, uint32_t pattern)
{
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_PATTERN, pattern & 3u);
}
void isp_rawfe_apb_set_black(struct isp_rawfe_apb_instance *this_inst, uint32_t black)
{
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_BLACK, black & 0x3FFu);
}
void isp_rawfe_apb_set_dgain(struct isp_rawfe_apb_instance *this_inst, uint32_t dgain)
{
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_DGAIN, dgain & 0xFFFu);
}
uint32_t isp_rawfe_apb_get_dgain(struct isp_rawfe_apb_instance *this_inst)
{
    return isp_rawfe_apb_read(this_inst, ISP_RAWFE_DGAIN);
}
void isp_rawfe_apb_set_wb(struct isp_rawfe_apb_instance *this_inst, uint32_t r, uint32_t g, uint32_t b)
{
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_WB_R, r & 0xFFFu);
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_WB_G, g & 0xFFFu);
    isp_rawfe_apb_write(this_inst, ISP_RAWFE_WB_B, b & 0xFFFu);
}
uint32_t isp_rawfe_apb_get_frames(struct isp_rawfe_apb_instance *this_inst)
{
    return isp_rawfe_apb_read(this_inst, ISP_RAWFE_STATUS) & 0xFFFFu;
}
void isp_rawfe_apb_get_stats(struct isp_rawfe_apb_instance *this_inst, struct isp_rawfe_stats *s)
{
    s->frames = isp_rawfe_apb_get_frames(this_inst);
    s->sum[0] = isp_rawfe_apb_read(this_inst, ISP_RAWFE_SUM_R);
    s->sum[1] = isp_rawfe_apb_read(this_inst, ISP_RAWFE_SUM_G);
    s->sum[2] = isp_rawfe_apb_read(this_inst, ISP_RAWFE_SUM_B);
    s->pixels = isp_rawfe_apb_read(this_inst, ISP_RAWFE_PIXCNT);
    s->wb[0]  = isp_rawfe_apb_read(this_inst, ISP_RAWFE_CUR_R);
    s->wb[1]  = isp_rawfe_apb_read(this_inst, ISP_RAWFE_CUR_G);
    s->wb[2]  = isp_rawfe_apb_read(this_inst, ISP_RAWFE_CUR_B);
}
