#include "../host/link_recovery.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    HvLinkRecovery s = {0};
    assert(hv_link_step(&s, 0, 100) == -1);
    assert(hv_link_step(&s, 1, 200) == -1);
    assert(hv_link_step(&s, 1, 1699) == -1);
    assert(hv_link_step(&s, 0, 1700) == 0);
    assert(hv_link_step(&s, 1, 3699) == -1);
    assert(hv_link_step(&s, 0, 3700) == 1);
    assert(hv_link_step(&s, 0, 9900) == -1);
    assert(hv_link_step(&s, 1, 10000) == -1);
    assert(hv_link_step(&s, 0, 50000) == 0);
    assert(hv_link_step(&s, 0, 52000) == 1);
    assert(!s.down && !s.deadline_ms);
    puts("Link recovery passed: idle, repeated requests, pause, resume");
}
