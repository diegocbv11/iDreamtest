#pragma once

/* Selected display rate is independent of temporary iOS thermal pressure. */
static inline unsigned hv_present_hz(unsigned hz, int pressure) {
    unsigned limit = pressure >= 3 ? 15 : pressure == 2 ? 24 : pressure == 1 ? 60 : hz;
    return hz < limit ? hz : limit;
}
