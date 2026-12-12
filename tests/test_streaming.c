#include "../devices/pvg_surface_refresh.h"
#include "../host/frame_queue.h"
#include <assert.h>
#include <stdio.h>
#include <sched.h>

static Queue q;
static void *producer(void *arg) {
    (void)arg;
    for (uint32_t i = 0; i < 100000; ++i)
        while (!push(&q, (uint8_t *)&i, sizeof i)) sched_yield();
    return NULL;
}
int main(void) {
    uint32_t saved[] = {5, 9, 0}, live[] = {5, 9, 0};
    assert(!hv_surface_pages_changed(saved, live, 3));
    live[2] = 13;
    assert(hv_surface_pages_changed(saved, live, 3));
    live[0] = 0;
    assert(!hv_surface_pages_changed(saved, live, 3));
    live[0] = 17;
    live[2] = 0;
    assert(hv_surface_pages_changed(saved, live, 3));
    uint8_t src[] = {1,2,3,4,5,6}, out[8] = {0};
    hv_copy_plane(out, 4, src, 3, 2);
    assert(!memcmp(out, (uint8_t[]){1,2,3,0,4,5,6,0}, 8));
    hv_copy_plane(out, 3, src, 3, 2);
    assert(!memcmp(out, src, 6));
    assert(!pthread_mutex_init(&q.mu, NULL));
    q.head = q.tail = UINT32_MAX - 100;
    static uint8_t packet[MAX_FRAME];
    for (unsigned i = 0; i < QUEUE; ++i) {
        packet[0] = i;
        assert(push(&q, packet, i % 2 ? 1514 : MAX_FRAME) == (i ? 1 : 2));
    }
    assert(!push(&q, packet, 1));
    for (unsigned i = 0; i < QUEUE; ++i) {
        Frame f = frame_peek(&q);
        assert(f.data == frame_peek(&q).data && f.data[0] == (uint8_t)i);
        assert(f.len == (i % 2 ? 1514 : MAX_FRAME));
        frame_consume(&q);
    }
    pthread_t t;
    assert(!pthread_create(&t, NULL, producer, NULL));
    for (uint32_t i = 0; i < 100000; ++i) {
        Frame f;
        while (!(f = frame_peek(&q)).data) sched_yield();
        assert(f.len == sizeof i && !memcmp(f.data, &i, sizeof i));
        frame_consume(&q);
    }
    assert(!pthread_join(t, NULL));
    assert(!frame_peek(&q).data);
    pthread_mutex_destroy(&q.mu);
    puts("Streaming checks passed: surface refresh, plane strides, queue wrap and 100000 ordered frames");
}
