#pragma once

#include <stdint.h>

/* The single-mode display page lives in guest RAM, which a saved Mac restores
   after the device state. Change only the rate on an initialized, idle page.
   Called while all guest CPUs are stopped. Keep pending swap notifications. */
static inline int hv_pvg_resume_rate(uint32_t *page, uint32_t hz) {
    if (!page || (hz != 30 && hz != 60 && hz != 120)) return 0;
    uint8_t *bytes = (uint8_t *)page;
    if (page[0] != 1 || page[0x208 / 4] != 1 || !page[0x210 / 4] ||
        page[0xfc0 / 4] != 2 || bytes[0xfa9]) return 0;
    uint32_t rate = page[0x214 / 4];
    if (rate == (hz << 16) || (rate != (30u << 16) && rate != (60u << 16) && rate != (120u << 16))) return 0;
    page[0x214 / 4] = hz << 16;
    uint32_t seq = page[0x200 / 4] + 1;
    page[0x200 / 4] = seq ? seq : 1;
    bytes[0xfa9] = 1;
    page[0xfc0 / 4] = 1;
    page[0x100 / 4] |= 4;
    return 1;
}
