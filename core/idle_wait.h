#pragma once
#include <stdint.h>

// Apple counter ticks at 24 MHz. CPU 0 services devices. Other CPUs are
// signalled on interrupts and can wait longer when their timers are off.
static inline uint64_t hv_idle_until(uint64_t now, uint64_t deadline, unsigned index) {
    uint64_t cap = now + (index && !deadline ? 720000ull : 240000ull);
    return deadline && deadline < cap ? deadline : cap;
}

static inline uint64_t hv_idle_remaining(uint64_t until, uint64_t now) {
    return until > now ? until - now : 0;
}
