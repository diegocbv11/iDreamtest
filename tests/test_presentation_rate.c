#include "../core/presentation_rate.h"
#include <assert.h>

int main(void) {
    HvPresentationRate locked = {.lock120 = 1};
    assert(hv_present_hz(&locked, 120, 0, 0) == 120);
    assert(hv_present_hz(&locked, 120, 1, 1) == 120);
    assert(hv_present_hz(&locked, 120, 2, 2) == 120);
    assert(hv_present_hz(&locked, 120, 2, 600) == 120);
    assert(hv_present_hz(&locked, 120, 3, 601) == 20);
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
