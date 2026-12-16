#ifndef ISP_CSC_APB_H_
#define ISP_CSC_APB_H_
#include <stdint.h>
#include "isp_csc_apb_regs.h"

/* ISP colour space converter RGB888 -> YUV422 (YUY2). It starts enabled with
 * BT.601 limited range after reset; these calls only change it. New settings
 * take effect at the next start of frame. */
struct isp_csc_apb_instance { uint32_t base_address; };

/* Coefficient set, signed Q2.10 (1024 = 1.0); rows Y, U (Cb), V (Cr), columns R, G, B. */
struct isp_csc_matrix {
    int16_t c[3][3];
    int16_t off[3];      /* Y, U, V offsets */
};

enum isp_csc_standard {
    ISP_CSC_BT601_LIMITED = 0,   /* reset default, Y 16..235 */
    ISP_CSC_BT601_FULL    = 1,   /* Y 0..255 (JPEG) */
    ISP_CSC_BT709_LIMITED = 2,   /* HD */
    ISP_CSC_BT709_FULL    = 3
};

uint8_t  isp_csc_apb_init(struct isp_csc_apb_instance *this_inst, uint32_t base_addr);
uint32_t isp_csc_apb_read(struct isp_csc_apb_instance *this_inst, uint32_t offset);
void     isp_csc_apb_write(struct isp_csc_apb_instance *this_inst, uint32_t offset, uint32_t value);
uint32_t isp_csc_apb_get_version(struct isp_csc_apb_instance *this_inst);
/* enable: 0 = grey test output (Y = G, U = V = 128); avg: chroma from the pixel pair average;
 * swap_uv: exchange U and V in the output */
void     isp_csc_apb_set_mode(struct isp_csc_apb_instance *this_inst, uint8_t enable, uint8_t avg, uint8_t swap_uv);
void     isp_csc_apb_set_matrix(struct isp_csc_apb_instance *this_inst, const struct isp_csc_matrix *m);
void     isp_csc_apb_get_matrix(struct isp_csc_apb_instance *this_inst, struct isp_csc_matrix *m);
uint8_t  isp_csc_apb_set_standard(struct isp_csc_apb_instance *this_inst, enum isp_csc_standard std);
uint32_t isp_csc_apb_get_frames(struct isp_csc_apb_instance *this_inst);
#endif
