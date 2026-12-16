#ifndef ISP_RAWFE_APB_H_
#define ISP_RAWFE_APB_H_
#include <stdint.h>
#include "isp_rawfe_apb_regs.h"

/* ISP RAW10 front end: black level, digital gain, white balance, statistics.
 * All settings have working reset values; these calls only change them. */
struct isp_rawfe_apb_instance { uint32_t base_address; };

struct isp_rawfe_stats {
    uint32_t frames;        /* frames with complete statistics (16 bit counter) */
    uint32_t sum[3];        /* R, G, B sums after black level (RAW10) */
    uint32_t pixels;        /* active pixels of the frame (R:G:B = 1:2:1) */
    uint32_t wb[3];         /* white balance gains applied to that frame, Q2.10 */
};

uint8_t  isp_rawfe_apb_init(struct isp_rawfe_apb_instance *this_inst, uint32_t base_addr);
uint32_t isp_rawfe_apb_read(struct isp_rawfe_apb_instance *this_inst, uint32_t offset);
void     isp_rawfe_apb_write(struct isp_rawfe_apb_instance *this_inst, uint32_t offset, uint32_t value);
uint32_t isp_rawfe_apb_get_version(struct isp_rawfe_apb_instance *this_inst);
void     isp_rawfe_apb_set_mode(struct isp_rawfe_apb_instance *this_inst, uint8_t enable, uint8_t awb_auto);
void     isp_rawfe_apb_set_pattern(struct isp_rawfe_apb_instance *this_inst, uint32_t pattern);   /* 0 RGGB 1 GRBG 2 GBRG 3 BGGR */
void     isp_rawfe_apb_set_black(struct isp_rawfe_apb_instance *this_inst, uint32_t black);       /* RAW10 codes */
void     isp_rawfe_apb_set_dgain(struct isp_rawfe_apb_instance *this_inst, uint32_t dgain);       /* Q4.8, 256 = 1.0 */
uint32_t isp_rawfe_apb_get_dgain(struct isp_rawfe_apb_instance *this_inst);
void     isp_rawfe_apb_set_wb(struct isp_rawfe_apb_instance *this_inst, uint32_t r, uint32_t g, uint32_t b); /* manual, Q2.10 */
uint32_t isp_rawfe_apb_get_frames(struct isp_rawfe_apb_instance *this_inst);
void     isp_rawfe_apb_get_stats(struct isp_rawfe_apb_instance *this_inst, struct isp_rawfe_stats *s);
#endif
