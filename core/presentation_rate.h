#pragma once
#include <stdint.h>

/* Keep guest refresh interrupts phase-aligned despite irregular device polls.
   Drop missed intervals instead of issuing a burst after a pause. */
static inline int hv_vblank_due(uint64_t *deadline, uint64_t period, uint64_t now) {
    if (!period || now < *deadline) return 0;
    uint64_t late = now - *deadline;
    *deadline = !*deadline || late >= period ? now + period : *deadline + period;
    return 1;
}

/* Owned by the serial presenter. No periodic timer while the display is idle. */
typedef struct {
    double hz, updated, serious_since;
    int serious, lock120;
} HvPresentationRate;

/* Pace requests including cursor-only updates at the selected rate. A
   wake a fraction early is preferable to missing the next display refresh. */
static inline double hv_present_delay(double last, double hz, double now) {
    if (last <= 0 || hz <= 0 || now < last - 0.0001) return 0;
    double delay = last + 1.0 / hz - now;
    return delay > 0.0001 ? delay : 0;
}

/* Dispatch wakes slightly late. Keep the locked cadence anchored to the
   scheduled slot instead of accumulating that latency on every frame.
   Rebase after stalls so there is no burst of catch-up work. */
static inline double hv_present_anchor(double last, double hz, double now, int locked) {
    if (!locked || hz != 120 || last <= 0) return now;
    double slot = last + 1.0 / hz;
    return now >= slot - 0.0001 && now <= slot + 0.002 ? slot : now;
}

static inline double hv_present_hz(HvPresentationRate *rate, unsigned selected,
                                   int pressure, double now) {
    if (rate->lock120 && selected == 120) return 120;
    if (!rate->hz) rate->hz = selected;
    if (pressure >= 2 && !rate->serious) rate->serious_since = now;
    rate->serious = pressure >= 2;

    double target = selected;
    if (pressure >= 3) {
        target = 20;
    } else if (pressure == 2 && now - rate->serious_since >= 10) {
        target = selected <= 30 ? 24 : 40;
    } else if (pressure >= 1) {
        target = 60;
    }
    if (target > selected) target = selected;

    // Limit changes even after a long pause. Recover more slowly to avoid
    // repeatedly surging back to full speed around the thermal threshold.
    double dt = now - rate->updated;
    rate->updated = now;
    if (dt < 0) dt = 0;
    if (dt > 0.05) dt = 0.05;
    double down = (pressure >= 3 ? 120 : 24) * dt;
    double up = 12 * dt;
    if (rate->hz > target + down) rate->hz -= down;
    else if (rate->hz < target - up) rate->hz += up;
    else rate->hz = target;
    return rate->hz;
}
