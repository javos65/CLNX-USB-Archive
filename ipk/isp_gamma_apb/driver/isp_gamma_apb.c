#include "isp_gamma_apb.h"

uint8_t isp_gamma_apb_init(struct isp_gamma_apb_instance *this_inst, uint32_t base_addr)
{
    if (!this_inst) return 1;
    this_inst->base_address = base_addr;
    return 0;
}
uint32_t isp_gamma_apb_read(struct isp_gamma_apb_instance *this_inst, uint32_t offset)
{
    return *(volatile uint32_t *)(this_inst->base_address + offset);
}
void isp_gamma_apb_write(struct isp_gamma_apb_instance *this_inst, uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(this_inst->base_address + offset) = value;
}
uint32_t isp_gamma_apb_get_version(struct isp_gamma_apb_instance *this_inst)
{
    return isp_gamma_apb_read(this_inst, ISP_GAMMA_VERSION);
}
void isp_gamma_apb_enable(struct isp_gamma_apb_instance *this_inst, uint8_t enable)
{
    isp_gamma_apb_write(this_inst, ISP_GAMMA_CTRL, enable ? ISP_GAMMA_CTRL_ENABLE : 0u);
}
uint8_t isp_gamma_apb_busy(struct isp_gamma_apb_instance *this_inst)
{
    return (isp_gamma_apb_read(this_inst, ISP_GAMMA_CTRL) & ISP_GAMMA_CTRL_BUSY) ? 1u : 0u;
}
void isp_gamma_apb_load_table(struct isp_gamma_apb_instance *this_inst, uint32_t sel, const uint8_t table[256])
{
    while (isp_gamma_apb_busy(this_inst)) ;
    isp_gamma_apb_write(this_inst, ISP_GAMMA_LUT_SEL, sel & 3u);
    isp_gamma_apb_write(this_inst, ISP_GAMMA_LUT_INDEX, 0u);
    for (uint32_t i = 0; i < 256u; i++)
        isp_gamma_apb_write(this_inst, ISP_GAMMA_LUT_DATA, table[i]);   /* index auto-increments */
}
uint8_t isp_gamma_apb_read_entry(struct isp_gamma_apb_instance *this_inst, uint32_t sel, uint32_t index)
{
    isp_gamma_apb_write(this_inst, ISP_GAMMA_LUT_SEL, sel & 3u);
    isp_gamma_apb_write(this_inst, ISP_GAMMA_LUT_INDEX, index & 0xFFu);
    return (uint8_t)(isp_gamma_apb_read(this_inst, ISP_GAMMA_LUT_DATA) & 0xFFu);
}
void isp_gamma_apb_restore_srgb(struct isp_gamma_apb_instance *this_inst)
{
    isp_gamma_apb_write(this_inst, ISP_GAMMA_RESTORE, 1u);
}
