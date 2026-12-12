#include "../core/presentation_rate.h"
#include <assert.h>

int main(void) {
    for (unsigned hz = 30; hz <= 120; hz *= 2) {
        assert(hv_present_hz(hz, 0) == hz);
        assert(hv_present_hz(hz, 1) == (hz == 30 ? 30 : 60));
        assert(hv_present_hz(hz, 2) == 24);
        assert(hv_present_hz(hz, 3) == 15);
        assert(hv_present_hz(hz, 0) == hz);
    }
}
