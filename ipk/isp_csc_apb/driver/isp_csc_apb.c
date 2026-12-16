#include "isp_csc_apb.h"

#define CSC_REG(i, off) (*(volatile uint32_t *)((i)->base_address + (off)))

/* Coefficients x 1024, rounded. Limited range: Y scaled by 219/255, C by 224/255. */
static const struct isp_csc_matrix csc_std[4] = {
    /* BT.601 limited */
    { { {  263,  516,  100 }, { -152, -298,  450 }, {  450, -377,  -73 } }, { 16, 128, 128 } },
    /* BT.601 full */
    { { {  306,  601,  117 }, { -173, -339,  512 }, {  512, -429,  -83 } }, {  0, 128, 128 } },
    /* BT.709 limited */
    { { {  187,  629,   63 }, { -103, -347,  450 }, {  450, -409,  -41 } }, { 16, 128, 128 } },
    /* BT.709 full */
    { { {  218,  732,   74 }, { -117, -395,  512 }, {  512, -465,  -47 } }, {  0, 128, 128 } },
};

uint8_t isp_csc_apb_init(struct isp_csc_apb_instance *this_inst, uint32_t base_addr)
{
    if (this_inst == 0) return 1;
    this_inst->base_address = base_addr;
    return 0;
}

uint32_t isp_csc_apb_read(struct isp_csc_apb_instance *this_inst, uint32_t offset)
{
    return CSC_REG(this_inst, offset);
}

void isp_csc_apb_write(struct isp_csc_apb_instance *this_inst, uint32_t offset, uint32_t value)
{
    CSC_REG(this_inst, offset) = value;
}

uint32_t isp_csc_apb_get_version(struct isp_csc_apb_instance *this_inst)
{
    return CSC_REG(this_inst, ISP_CSC_VERSION);
}

void isp_csc_apb_set_mode(struct isp_csc_apb_instance *this_inst, uint8_t enable, uint8_t avg, uint8_t swap_uv)
{
    CSC_REG(this_inst, ISP_CSC_CTRL) = (enable ? ISP_CSC_CTRL_ENABLE : 0u) |
                                       (avg ? ISP_CSC_CTRL_AVG : 0u) |
                                       (swap_uv ? ISP_CSC_CTRL_SWAP_UV : 0u);
}

void isp_csc_apb_set_matrix(struct isp_csc_apb_instance *this_inst, const struct isp_csc_matrix *m)
{
    uint32_t r, c;
    for (r = 0; r < 3; r++)
        for (c = 0; c < 3; c++)
            CSC_REG(this_inst, ISP_CSC_CY0 + 4u * (3u * r + c)) = (uint32_t)m->c[r][c] & 0xFFFu;
    for (r = 0; r < 3; r++)
        CSC_REG(this_inst, ISP_CSC_OFF_Y + 4u * r) = (uint32_t)m->off[r] & 0x1FFu;
}

void isp_csc_apb_get_matrix(struct isp_csc_apb_instance *this_inst, struct isp_csc_matrix *m)
{
    uint32_t r, c;
    for (r = 0; r < 3; r++)
        for (c = 0; c < 3; c++)
            m->c[r][c] = (int16_t)CSC_REG(this_inst, ISP_CSC_CY0 + 4u * (3u * r + c));
    for (r = 0; r < 3; r++)
        m->off[r] = (int16_t)CSC_REG(this_inst, ISP_CSC_OFF_Y + 4u * r);
}

uint8_t isp_csc_apb_set_standard(struct isp_csc_apb_instance *this_inst, enum isp_csc_standard std)
{
    if ((uint32_t)std > 3u) return 1;
    isp_csc_apb_set_matrix(this_inst, &csc_std[std]);
    return 0;
}

uint32_t isp_csc_apb_get_frames(struct isp_csc_apb_instance *this_inst)
{
    return CSC_REG(this_inst, ISP_CSC_FRAMES) & 0xFFFFu;
}
