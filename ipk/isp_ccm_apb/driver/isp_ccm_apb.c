#include "isp_ccm_apb.h"

uint8_t isp_ccm_apb_init(struct isp_ccm_apb_instance *this_inst, uint32_t base_addr)
{
    if (!this_inst) return 1;
    this_inst->base_address = base_addr;
    return 0;
}
uint32_t isp_ccm_apb_read(struct isp_ccm_apb_instance *this_inst, uint32_t offset)
{
    return *(volatile uint32_t *)(this_inst->base_address + offset);
}
void isp_ccm_apb_write(struct isp_ccm_apb_instance *this_inst, uint32_t offset, uint32_t value)
{
    *(volatile uint32_t *)(this_inst->base_address + offset) = value;
}
uint32_t isp_ccm_apb_get_version(struct isp_ccm_apb_instance *this_inst) { return isp_ccm_apb_read(this_inst, ISP_CCM_VERSION); }
void isp_ccm_apb_enable(struct isp_ccm_apb_instance *this_inst, uint8_t on)
{
    isp_ccm_apb_write(this_inst, ISP_CCM_CTRL, on ? ISP_CCM_CTRL_ENABLE : 0u);
}
void isp_ccm_apb_set_matrix(struct isp_ccm_apb_instance *this_inst, const int16_t m[9], const int16_t off[3])
{
    for (int i = 0; i < 9; i++)
        isp_ccm_apb_write(this_inst, ISP_CCM_M00 + 4u * (uint32_t)i, (uint32_t)m[i] & 0x1FFFu);
    for (int i = 0; i < 3; i++)
        isp_ccm_apb_write(this_inst, ISP_CCM_OFF_R + 4u * (uint32_t)i, (uint32_t)off[i] & 0x1FFu);
}
void isp_ccm_apb_set_identity(struct isp_ccm_apb_instance *this_inst)
{
    static const int16_t m[9] = { ISP_CCM_ONE, 0, 0, 0, ISP_CCM_ONE, 0, 0, 0, ISP_CCM_ONE };
    static const int16_t o[3] = { 0, 0, 0 };
    isp_ccm_apb_set_matrix(this_inst, m, o);
}
