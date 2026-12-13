#include "../core/presentation_rate.h"
#include <assert.h>
#include "../devices/pvg_display_timing.h"

static void test_restore(void) {
    uint32_t page[0x4000 / 4] = {0};
    assert(!hv_pvg_resume_rate(page, 120));
    page[0] = page[0x208 / 4] = page[0x200 / 4] = 1;
    page[0x100 / 4] = page[0xfc0 / 4] = 2;
    page[0x210 / 4] = 1878u << 16 | 2670u;
    page[0x214 / 4] = 60u << 16;
    assert(!hv_pvg_resume_rate(page, 60));
    assert(!hv_pvg_resume_rate(page, 0));
    assert(hv_pvg_resume_rate(page, 120));
    assert(page[0x214 / 4] == 120u << 16 && page[0x210 / 4] == (1878u << 16 | 2670u));
    assert(page[0x100 / 4] == 6 && page[0x200 / 4] == 2);
    assert(!hv_pvg_resume_rate(page, 30)); /* awaiting acknowledgement */
    ((uint8_t *)page)[0xfa9] = 0;
    page[0xfc0 / 4] = 2;
    assert(hv_pvg_resume_rate(page, 30));
}

int main(void) {
    test_restore();
    for (unsigned hz = 30; hz <= 120; hz *= 2) {
        assert(hv_present_delay(0, hz, 1) == 0);
        assert(hv_present_delay(2, hz, 2 + 1.0 / hz) == 0);
        assert(hv_present_delay(2, hz, 3) == 0);
        double delay = hv_present_delay(2, hz, 2.001);
        assert(delay > 1.0 / hz - 0.00101 && delay < 1.0 / hz - 0.00099);
        /* Multiple requests within a frame wait for the same deadline. */
        double last = 1;
        unsigned submitted = 0;
        for (int i = 1; i <= 480; ++i) {
            double now = 1 + i / 480.0;
            if (hv_present_delay(last, hz, now) == 0) {
                last = now;
                submitted++;
            }
        }
        assert(submitted == hz);
    }
    double anchor = 1, now = 1;
    for (int i = 1; i <= 1200; i++) {
        now += 0.001;
        now += hv_present_delay(anchor, 120, now) + (i % 5) * 0.0003;
        anchor = hv_present_anchor(anchor, 120, now, 1);
        assert(now >= 1 + i / 120.0 - 1e-8 && now < 1 + i / 120.0 + 0.0013);
    }
    assert(hv_present_anchor(anchor, 120, 15, 1) == 15);
    assert(hv_present_anchor(1, 120, 1.009, 0) == 1.009);
    assert(hv_present_anchor(1, 20, 1.051, 1) == 1.051);
    assert(hv_present_delay(1.00005, 120, 1) > 0.008);
    HvPresentationRate locked = {.lock120 = 1};
    assert(hv_present_hz(&locked, 120, 0, 0) == 120);
    assert(hv_present_hz(&locked, 120, 1, 1) == 120);
    assert(hv_present_hz(&locked, 120, 2, 2) == 120);
    assert(hv_present_hz(&locked, 120, 2, 600) == 120);
    assert(hv_present_hz(&locked, 120, 3, 601) == 120);
    for (int i = 0; i < 7200; i++)
        assert(hv_present_hz(&locked, 120, i % 4, 601 + i / 120.0) == 120);
    uint64_t due = 0;
    assert(!hv_vblank_due(&due, 0, 1000));
    unsigned ticks = 0;
    for (uint64_t t = 0; t < 24000000; t += 13333)
        ticks += hv_vblank_due(&due, 200000, t);
    assert(ticks == 120 && due == 24000000);
    assert(hv_vblank_due(&due, 200000, 96000000));
    assert(!hv_vblank_due(&due, 200000, 96000001));
    assert(hv_present_hz(&locked, 120, 2, 602) == 120);
    assert(hv_present_hz(&locked, 60, 0, 603) == 60);
    for (unsigned hz = 30; hz <= 120; hz *= 2) {
        HvPresentationRate r = {0};
        double last = hv_present_hz(&r, hz, 0, 2);
        assert(last == hz);
        for (int i = 0; i <= 4200; i++) {
            int p = i < 1500 ? 2 : i < 1800 ? 3 : i < 3000 ? 0 : 1;
            double v = hv_present_hz(&r, hz, p, 2 + i * 0.01);
            assert(v <= hz && v >= 20);
            assert(last - v <= (p == 3 ? 1.201 : 0.241) && v - last <= 0.121);
            if (i == 900 || i == 4200) assert(v == (hz == 30 ? 30 : 60));
            if (i == 1499) assert(v == (hz == 30 ? 24 : 40));
            if (i == 1799) assert(v == 20);
            if (i == 2999) assert(v == hz);
            last = v;
        }
        assert(hv_present_hz(&r, hz, 2, 1000) == last);
    }
}
