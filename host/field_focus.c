#include "field_focus.h"
#include "share.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Accessed by the UI and share server workers. One waiter per virtual Mac.
// Use monotonic time for the lifetime of a tap, regardless of clock changes.
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int waiting, delivered;
static uint64_t current;
static double expires, last_wait;
static void (*callback)(uint64_t);

static double monotonic(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + t.tv_nsec / 1e9;
}

int hv_field_ready(void) {
    pthread_mutex_lock(&mu);
    int ready = waiting || (last_wait > 0 && monotonic() - last_wait < 3);
    pthread_mutex_unlock(&mu);
    return ready;
}

void hv_field_cancel(void) {
    pthread_mutex_lock(&mu);
    current = 0;
    callback = NULL;
    pthread_mutex_unlock(&mu);
}

uint64_t hv_field_tap(void (*confirmed)(uint64_t)) {
    uint64_t nonce;
    arc4random_buf(&nonce, sizeof nonce);
    pthread_mutex_lock(&mu);
    double now = monotonic();
    current = (waiting || (last_wait > 0 && now - last_wait < 3)) ? nonce : 0;
    nonce = current;
    expires = now + 1.25;
    delivered = 0;
    callback = nonce ? confirmed : NULL;
    pthread_cond_signal(&changed);
    pthread_mutex_unlock(&mu);
    return nonce;
}

// A PUT with an empty body either waits for the next tap or confirms a field.
int hv_field_exchange(const char *tag, char reply[17]) {
    pthread_mutex_lock(&mu);
    if (!strcmp(tag, "wait")) {
        if (waiting) { pthread_mutex_unlock(&mu); return 409; }
        waiting = 1;
        struct timespec until;
        clock_gettime(CLOCK_REALTIME, &until);
        until.tv_sec += 20;
        while (!current || delivered || monotonic() >= expires) {
            if (pthread_cond_timedwait(&changed, &mu, &until) != 0) break;
        }
        waiting = 0;
        last_wait = monotonic();
        int send = current && !delivered && last_wait < expires;
        if (send) {
            delivered = 1;
            snprintf(reply, 17, "%016llx", (unsigned long long)current);
        }
        pthread_mutex_unlock(&mu);
        return send ? 200 : 204;
    }
    char expected[17];
    snprintf(expected, sizeof expected, "%016llx", (unsigned long long)current);
    if (!current || !delivered || !callback || strcmp(tag, expected) || monotonic() >= expires) {
        pthread_mutex_unlock(&mu);
        return 409;
    }
    uint64_t id = current;
    void (*notify)(uint64_t) = callback;
    current = 0;
    callback = NULL;
    pthread_mutex_unlock(&mu);
    notify(id);
    return 204;
}
