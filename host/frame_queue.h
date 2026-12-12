#pragma once
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define QUEUE 512
#define MAX_FRAME 65550
typedef struct Frame {
    uint32_t len;
    uint8_t *data;
} Frame;

typedef struct Queue {
    Frame f[QUEUE];
    uint32_t head, tail;
    pthread_mutex_t mu;
    uint8_t storage[QUEUE][1536]; /* Ethernet with 1500-byte MTU */
} Queue;

/* Multiple producers, one consumer. A peek reserves its slot until consume.
   Return 2 for an empty-to-readable transition, 1 for an appended frame. */
static inline int push(Queue *q, const uint8_t *data, uint32_t len) {
    if (!len || len > MAX_FRAME) return 0;
    pthread_mutex_lock(&q->mu);
    int ok = 0;
    uint32_t tail = q->tail, slot = tail % QUEUE;
    if (tail - q->head < QUEUE) {
        Frame *f = &q->f[slot];
        f->data = len <= sizeof q->storage[slot] ? q->storage[slot] : malloc(len);
        if (f->data) {
            memcpy(f->data, data, len);
            f->len = len;
            ok = tail == q->head ? 2 : 1;
            __atomic_store_n(&q->tail, tail + 1, __ATOMIC_RELEASE);
        }
    }
    pthread_mutex_unlock(&q->mu);
    return ok;
}

static inline Frame frame_peek(Queue *q) {
    pthread_mutex_lock(&q->mu);
    Frame f = {0, NULL};
    if (q->head != q->tail) f = q->f[q->head % QUEUE];
    pthread_mutex_unlock(&q->mu);
    return f;
}

static inline void frame_consume(Queue *q) {
    pthread_mutex_lock(&q->mu);
    uint32_t slot = q->head % QUEUE;
    uint8_t *bytes = q->f[slot].data;
    if (bytes != q->storage[slot]) free(bytes);
    q->f[slot].data = NULL;
    q->head++;
    pthread_mutex_unlock(&q->mu);
}
