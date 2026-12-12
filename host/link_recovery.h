#pragma once
#include <stdint.h>

/* Called only by the board poller under the device lock. No detached timers
   can outlive a Mac or change the next Mac's network adapter. */
typedef struct {
    uint64_t deadline_ms;
    int down;
} HvLinkRecovery;

static inline int hv_link_step(HvLinkRecovery *s, int requested, uint64_t now_ms) {
    if (requested && !s->deadline_ms) s->deadline_ms = now_ms + 1500;
    if (!s->deadline_ms || now_ms < s->deadline_ms) return -1;
    if (!s->down) {
        s->down = 1;
        s->deadline_ms = now_ms + 2000;
        return 0;
    }
    *s = (HvLinkRecovery){0};
    return 1;
}
