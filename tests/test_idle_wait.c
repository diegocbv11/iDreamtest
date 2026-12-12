#include "idle_wait.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    const uint64_t now = 10000000000ull;
    assert(hv_idle_until(now, 0, 0) == now + 240000);
    assert(hv_idle_until(now, 0, 1) == now + 720000);
    for (unsigned cpu = 0; cpu < 8; ++cpu) {
        assert(hv_idle_until(now, now + 400000, cpu) == now + 240000);
        assert(!hv_idle_remaining(hv_idle_until(now, now - 1, cpu), now));
        uint64_t end = hv_idle_until(now, now + 600, cpu);
        assert(hv_idle_remaining(end, now + 100) == 500);
        assert(!hv_idle_remaining(end, now + 600));
        assert(!hv_idle_remaining(end, now + 601));
    }
    puts("Idle deadline tests passed");
}
