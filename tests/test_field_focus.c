#include "field_focus.h"
#include "share.h"
#include <assert.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>

static uint64_t confirmed;
static void received(uint64_t token) { confirmed = token; }
static void *listen_once(void *out) {
    assert(hv_field_exchange("wait", out) == 200);
    return NULL;
}
int main(void) {
    char first[17], second[17], reply[17];
    pthread_t thread;
    assert(!hv_field_tap(received));
    assert(!pthread_create(&thread, NULL, listen_once, first));
    for (int i = 0; i < 1000 && !hv_field_ready(); ++i) usleep(1000);
    assert(hv_field_ready());
    assert(hv_field_exchange("wait", reply) == 409);
    uint64_t id = hv_field_tap(received);
    assert(id && !pthread_join(thread, NULL));
    assert(hv_field_exchange("bogus", reply) == 409);
    assert(!confirmed);
    assert(hv_field_exchange(first, reply) == 204 && confirmed == id);
    assert(hv_field_exchange(first, reply) == 409);
    confirmed = 0;
    assert(hv_field_tap(received) && hv_field_exchange("wait", first) == 200);
    assert(hv_field_tap(received) && hv_field_exchange("wait", second) == 200);
    assert(hv_field_exchange(first, reply) == 409);
    hv_field_cancel();
    assert(hv_field_exchange(second, reply) == 409);
    assert(hv_field_tap(received) && hv_field_exchange("wait", first) == 200);
    usleep(1300000);
    assert(hv_field_exchange(first, reply) == 409 && !confirmed);
    puts("DuoFocus: pairing, single use, cancellation, stale, forged and expired signals passed.");
}
