#include "virtio_input.h"
#include "xhci.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Real virtio / xHCI input paths; count device wakes without running a guest CPU. */
static HvMachine machine;
static HvVirtioInput mouse;
static HvXhci pad;
static uint32_t guest[4096];

static void mouse_reports(void) {
    mouse.vio.m = &machine;
    pthread_mutex_init(&mouse.mu, NULL);
    const HvInputEvent axes[] = {{HV_EV_REL, HV_REL_X, -9}, {HV_EV_REL, HV_REL_Y, 3}};
    const HvInputEvent syn = {HV_EV_SYN, 0, 0};
    _Static_assert(sizeof(HvInputEvent) == 8, "mouse event wire size");

    for (int i = 0; i < 2; i++)
        hv_virtio_input_send(&mouse, axes[i].type, axes[i].code, axes[i].value);
    hv_virtio_input_send(&mouse, syn.type, syn.code, syn.value);
    assert(machine.stats.kick_src[3] == 3 && mouse.tail == 3);
    hv_virtio_input_report(&mouse, axes, 2);
    assert(machine.stats.kick_src[3] == 4 && mouse.tail == 6);
    assert(!memcmp(mouse.ring, mouse.ring + 3, 3 * sizeof(*axes)));
    hv_virtio_input_report(&mouse, NULL, 0);
    assert(machine.stats.kick_src[3] == 4 && mouse.tail == 6);

    mouse.head = mouse.tail = UINT32_MAX - 1;
    hv_virtio_input_report(&mouse, axes, 2);
    assert(mouse.tail == 1 && mouse.dropped == 0);
    assert(!memcmp(&mouse.ring[HV_VINPUT_RING - 2], axes, sizeof(axes)));
    assert(!memcmp(&mouse.ring[0], &syn, sizeof(syn)));

    /* Idle poll skips when head == tail (lock-free fast path). */
    mouse.vio.status = 4;
    mouse.vio.q[0].enabled = 1;
    mouse.head = mouse.tail;
    hv_virtio_input_poll(&mouse);
    assert(mouse.delivered == 0);
    pthread_mutex_destroy(&mouse.mu);
}

static void touch_reports(void) {
    pad.m = &machine;
    pthread_mutex_init(&pad.mu, NULL);
    pad.slots[1].dev = 1;
    pad.slots[1].ep_running[2] = 1;
    pad.slots[1].ep[2].dequeue = 0x1000;
    pad.slots[1].ep[2].ccs = 1;
    for (int i = 0; i < 7; i++) {
        uint32_t trb[4] = {0x2000 + 64u * i, 0, 64, 1 << 10 | 1};
        memcpy((uint8_t *)guest + 16 * i, trb, sizeof(trb));
    }
    machine.stats.kick_src[3] = 0;
    hv_xhci_touch(&pad, 1, 0, 300, 500, 10);
    hv_xhci_touch(&pad, 2, 0, 900, 500, 11);
    hv_xhci_touch(&pad, 1, 1, 310, 505, 18);
    hv_xhci_touch(&pad, 2, 1, 910, 505, 18);
    assert(pad.tp_rtail == 2 && machine.stats.kick_src[3] == 2);
    hv_xhci_touch_frame(&pad, 18);
    assert(pad.tp_rtail == 3 && machine.stats.kick_src[3] == 3);
    hv_xhci_touch(&pad, 1, 2, 0, 0, 21);
    hv_xhci_touch(&pad, 2, 2, 0, 0, 21);
    assert(pad.tp_rtail == 7 && machine.stats.kick_src[3] == 5);
    hv_xhci_poll(&pad);
    assert(pad.tp_delivered == 7 && pad.tp_rhead == pad.tp_rtail);
    assert(pad.tp_multi_logs == (getenv("HV_XHCI_LOG") ? 3u : 0u));
    const uint8_t *delivered = (const uint8_t *)guest + 0x1000;
    assert(pad.tp_rlen[2] == 30 && !memcmp(delivered + 2 * 64, pad.tp_reports[2], 30));
    assert(pad.tp_rlen[6] == 12 && !memcmp(delivered + 6 * 64, pad.tp_reports[6], 12));
    assert(pad.tp_ts == 24);
    /* Idle xHCI poll returns immediately without touching queues. */
    hv_xhci_poll(&pad);
    assert(pad.tp_delivered == 7);
    pthread_mutex_destroy(&pad.mu);
}

/* Give an endpoint no guest transfers until after the entire input burst. */
static void drain(HvXhci *x, int dev, unsigned slots, unsigned stride) {
    memset(guest, 0, sizeof guest);
    x->slots[1].dev = dev;
    x->slots[1].ep_running[2] = 1;
    x->slots[1].ep[2].dequeue = 0x1000;
    x->slots[1].ep[2].ccs = 1;
    for (unsigned i = 0; i < slots; i++) {
        uint32_t trb[4] = {0x3000u + stride * i, 0, stride, 1 << 10 | 1};
        memcpy((uint8_t *)guest + i * 16, trb, sizeof trb);
    }
    hv_xhci_poll(x);
}

static void first_key(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    hv_xhci_key(&x, 4, 1);
    hv_xhci_key(&x, 4, 0);
    hv_xhci_poll(&x);
    assert(!x.delivered);
    drain(&x, 0, 2, 8);
    const uint8_t *out = (const uint8_t *)guest + 0x2000;
    assert(x.delivered == 2 && out[2] == 4 && out[10] == 0);
    hv_xhci_poll(&x);
    assert(x.delivered == 2);
    pthread_mutex_destroy(&x.mu);
    puts("First key: press and release delivered once on first ready poll");
}

static unsigned sample_ms(const uint8_t *r) {
    return (r[9] >> 3) | ((unsigned)r[10] << 5) | ((unsigned)r[11] << 13);
}

static int sample_x(const uint8_t *f) {
    int x = f[0] | ((f[1] & 0x1f) << 8);
    return (x & 0x1000 ? x - 0x2000 : x) + HV_TP_SENSOR_X / 2;
}

static int sample_y(const uint8_t *f) {
    int y = (f[1] >> 5) | (f[2] << 3) | ((f[3] & 3) << 11);
    return HV_TP_SENSOR_Y / 2 - (y & 0x1000 ? y - 0x2000 : y);
}

static void paired_scroll(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    const uint8_t *out = (const uint8_t *)guest + 0x2000;
    for (unsigned i = 0; i < 1000; i++) {
        int a = i % 2 ? 1 : 9, b = a + 1;
        uint32_t t = 500 + i * 64;
        machine.stats.kick_src[3] = 0;
        hv_xhci_touch_pair(&x, 0, a, 300, 2400, b, 900, 2450, t);
        for (int j = 1; j <= 4; j++) {
            int dy = (j <= 2 ? j : 4 - j) * (i % 2 ? 45 : -45);
            hv_xhci_touch_pair(&x, 1, a, 300, 2400 + dy, b, 900, 2450 + dy, t + 8*j);
        }
        hv_xhci_touch_pair(&x, 2, a, 0, 0, b, 0, 0, t + 40);
        hv_xhci_touch_pair(&x, 2, a, 0, 0, b, 0, 0, t + 41);
        hv_xhci_touch_pair(&x, 1, a, 1, 1, b, 1, 1, t + 42);
        assert(x.tp_rtail - x.tp_rhead == 7 && machine.stats.kick_src[3] == 6);
        drain(&x, 1, 7, 64);
        assert(x.tp_rhead == x.tp_rtail && x.tp_delivered == (i+1)*7);
        for (int j = 0; j < 6; j++) {
            const uint8_t *r = out + 64*j;
            int dy = (j <= 2 ? j : j < 4 ? 4 - j : 0) * (i % 2 ? 45 : -45);
            assert(sample_ms(r) == t + 8*j);
            assert((r[20] & 15) == a && (r[29] & 15) == b);
            assert(r[15] >> 5 == (j == 5 ? 7 : 4) && r[24] >> 5 == r[15] >> 5);
            assert(sample_y(r+12) == 2400 + dy && sample_y(r+21) == 2450 + dy);
        }
        assert(out[6*64 + 7] == 2 && sample_ms(out+6*64) == t + 41);
    }
    hv_xhci_touch_pair(&x, 0, 1, 300, 400, 2, 900, 400, 71000);
    hv_xhci_touch_pair(&x, 0, 1, 300, 500, 2, 900, 500, 71008);
    hv_xhci_touch_pair(&x, 2, 1, 0, 0, 2, 0, 0, 71020);
    drain(&x, 1, 5, 64);
    assert(out[64+15] >> 5 == 7 && out[64+24] >> 5 == 7);
    assert(sample_y(out+128+12) == 500 && out[4*64+7] == 2);
    assert(x.tp_rhead == x.tp_rtail);
    pthread_mutex_destroy(&x.mu);
    puts("Paired scroll: 1000 up/down reversals, synchronized USB contacts and releases");
}

static void login_reconfigure(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    for (unsigned i = 0; i < 100; ++i) {
        hv_xhci_key(&x, 4, 1);
        hv_xhci_key(&x, 4, 0);
        hv_xhci_touch(&x, 1, 0, 400, 800, 200);
        hv_xhci_touch(&x, 2, 0, 950, 800, 201);
        hv_xhci_touch_button(&x, 1);
        pthread_mutex_lock(&x.mu);
        hv_xhci_reconfigure_pad_locked(&x);
        pthread_mutex_unlock(&x.mu);
        assert(x.tp_rhead == x.tp_rtail && !x.tp_button);
        assert(x.rtail - x.rhead == 2);
        // Only one finger continues moving. The other lifts without moving.
        hv_xhci_touch(&x, 2, 2, 950, 800, 205);
        assert(x.tp_rhead == x.tp_rtail);
        hv_xhci_touch(&x, 1, 1, 450, 830, 210);
        hv_xhci_touch_frame(&x, 210);
        hv_xhci_touch(&x, 1, 1, 520, 840, 220);
        hv_xhci_touch_frame(&x, 220);
        hv_xhci_touch(&x, 1, 2, 520, 840, 225);
        const uint8_t *out = (const uint8_t *)guest + 0x2000;
        drain(&x, 0, 2, 8);
        assert(out[2] == 4 && out[10] == 0 && x.rhead == x.rtail);
        drain(&x, 1, 4, 64);
        assert(x.tp_rhead == x.tp_rtail && x.tp_delivered == (i+1)*4);
        assert(sample_x(out+12) == 450 && sample_x(out+64+12) == 520);
        assert(sample_ms(out) == 210 && sample_ms(out+64) == 220);
        assert((out[15] >> 5) == 4 && out[3*64+7] == 2);
        for (int k = 0; k < 4; ++k) assert(!out[64*k+1]);
    }
    pthread_mutex_destroy(&x.mu);
    puts("Login USB reconfiguration: 100 cycles kept active motion and key pairs without stale clicks");
}

static void stalled_input(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    x.tp_rhead = x.tp_rtail = UINT32_MAX - 19;
    hv_xhci_touch(&x, 1, 0, 200, 500, 100);
    hv_xhci_touch(&x, 2, 0, 800, 500, 101);
    for (int i = 1; i <= 180; ++i) {
        int pos = i <= 90 ? i : 180 - i; /* one finger reverses while the other keeps moving */
        hv_xhci_touch(&x, 1, 1, 200 + pos, 500, 101 + 8 * i);
        hv_xhci_touch(&x, 2, 1, 800 + i, 500, 101 + 8 * i);
        hv_xhci_touch_frame(&x, 101 + 8 * i);
    }
    hv_xhci_touch(&x, 1, 2, 0, 0, 1550);
    hv_xhci_touch(&x, 2, 2, 0, 0, 1551);
    hv_xhci_touch_button(&x, 1);
    hv_xhci_touch_button(&x, 0);
    drain(&x, 1, HV_TP_REPORTS, 64);
    const uint8_t *out = (const uint8_t *)guest + 0x2000;
    unsigned n = (unsigned)x.tp_delivered;
    assert(n >= 10 && n <= HV_TP_REPORTS && x.tp_rhead == x.tp_rtail);
    assert(out[(n-1)*64+7] == 2 && out[(n-2)*64+1] == 1 && out[(n-1)*64+1] == 0);
    assert(out[12+8] % 16 == 1 && out[64+21+8] % 16 == 2);
    assert(sample_ms(out) == 100 && sample_ms(out + 64) == 101);
    /* The last two motion samples still have their original speed and two-finger geometry. */
    const uint8_t *last = out + (n - 7) * 64, *prev = last - 64;
    assert(sample_ms(prev) == 101 + 8 * 179 && sample_ms(last) == 101 + 8 * 180);
    assert(sample_x(last+12) == 200 && sample_x(last+21) == 980);
    assert(sample_x(prev+12) == 201 && sample_x(prev+21) == 979);
    int reversed = 0;
    for (unsigned i = 1; i < n - 6; i++) {
        const uint8_t *p = out + i * 64;
        if (sample_ms(p) == 101 + 8 * 90 && sample_x(p+12) == 290 && sample_x(p+21) == 890) reversed++;
    }
    assert(reversed == 1);
    assert((last[64+15] >> 5) == 7 && (last[64+24] >> 5) == 4);
    assert((last[2*64+12+8] & 15) == 2 && (last[3*64+15] >> 5) == 7 && last[4*64+7] == 2);
    for (unsigned i = 1; i < n - 2; i++) assert(sample_ms(out + i*64) > sample_ms(out + (i-1)*64));
    printf("stalled pad: %u USB reports, final two of 180 motion samples plus all release/button edges delivered\n", n);

    /* A stall filled only with edges has no disposable movement; still deliver the final released state. */
    x.tp_rhead = x.tp_rtail = x.tp_delivered = 0;
    for (int i = 0; i < HV_TP_REPORTS + 1; ++i) hv_xhci_touch_button(&x, !(i & 1));
    drain(&x, 1, HV_TP_REPORTS, 64);
    assert(x.tp_delivered == HV_TP_REPORTS && out[(HV_TP_REPORTS-1)*64+1] == 1);
    hv_xhci_touch_button(&x, 0);
    drain(&x, 1, HV_TP_REPORTS, 64);
    assert(x.tp_delivered == HV_TP_REPORTS + 1 && out[1] == 0);

    for (int i = 0; i < HV_XHCI_REPORTS - 1; ++i) hv_xhci_key(&x, 4, !(i & 1));
    hv_xhci_key(&x, 0xe1, 1);
    hv_xhci_key(&x, 0xe1, 0);
    hv_xhci_key(&x, 4, 0);
    drain(&x, 0, HV_XHCI_REPORTS, 8);
    assert(x.delivered == HV_XHCI_REPORTS && !memcmp(out + (HV_XHCI_REPORTS - 1)*8, (uint8_t[8]){0}, 8));
    pthread_mutex_destroy(&x.mu);
}

static void saved_input_validation(void) {
    HvXhci x = {0};
    x.tp_rhead = UINT32_MAX;
    x.tp_rtail = x.tp_rhead + 2;
    x.tp_rlen[0] = HV_TP_REPORT_LEN;
    x.tp_rlen[1] = 255; /* inactive slots may contain old bytes */
    for (unsigned len = 0; len <= UINT8_MAX; len++) {
        x.tp_rlen[HV_TP_REPORTS - 1] = (uint8_t)len;
        assert(hv_xhci_input_state_valid(&x) == (len >= 12 && len <= HV_TP_REPORT_LEN && (len-12)%9 == 0));
    }
    x.tp_rlen[HV_TP_REPORTS - 1] = 12;
    x.tp_rtail = x.tp_rhead + HV_TP_REPORTS + 1;
    assert(!hv_xhci_input_state_valid(&x));
    x.tp_rtail = x.tp_rhead;
    x.rtail = HV_XHCI_REPORTS + 1;
    assert(!hv_xhci_input_state_valid(&x));
    x.rtail = HV_XHCI_REPORTS;
    x.tp_f1_len = -1;
    assert(!hv_xhci_input_state_valid(&x));
    x.tp_f1_len = sizeof x.tp_f1 + 1;
    assert(!hv_xhci_input_state_valid(&x));
    x.tp_f1_len = sizeof x.tp_f1;
    assert(hv_xhci_input_state_valid(&x));
    x.abs_tail = HV_XHCI_REPORTS + 1;
    assert(!hv_xhci_input_state_valid(&x));
    x.abs_tail = HV_XHCI_REPORTS;
    assert(hv_xhci_input_state_valid(&x));
}

static void absolute_pointer_reports(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    /* Out-of-range coordinates rejected. */
    assert(!hv_xhci_absolute(&x, -1, 100, 0));
    assert(!hv_xhci_absolute(&x, 32768, 100, 0));
    assert(!hv_xhci_absolute(&x, 100, 32768, 0));
    assert(x.abs_tail == 0);

    /* Consecutive motion with unchanged buttons coalesces in place; button edge preserves slot. */
    assert(hv_xhci_absolute(&x, 1000, 2000, 0));
    assert(hv_xhci_absolute(&x, 1500, 2500, 0));
    assert(x.abs_tail == 1);
    assert(hv_xhci_absolute(&x, 1500, 2500, 1));
    assert(hv_xhci_absolute(&x, 1600, 2600, 1));
    assert(hv_xhci_absolute(&x, 1600, 2600, 0));
    assert(x.abs_tail == 4);
    /* A new hover while the guest is busy must not move the old release. */
    assert(hv_xhci_absolute(&x, 24000, 30000, 0));
    assert(hv_xhci_absolute(&x, 25000, 31000, 0));
    assert(x.abs_tail == 5);
    assert(hv_xhci_absolute(&x, 2000, 3000, 1));
    assert(x.abs_state[0] == 1 && x.abs_state[1] == 1);
    hv_xhci_absolute_cancel(&x);
    assert(x.abs_state[0] == 1 && !x.abs_state[1] && x.abs_tail == 7);

    drain(&x, 2, 7, 8);
    assert(x.abs_head == x.abs_tail);
    const uint8_t *out = (const uint8_t *)guest + 0x2000;
    /* Report 1 carries buttons followed by two little-endian 12-bit axes. */
    const int coords[][3] = {{0,1500,2500},{1,1500,2500},{1,1600,2600},{0,1600,2600},
                             {0,25000,31000},{1,2000,3000},{0,2000,3000}};
    for (int i = 0; i < 7; i++) {
        const uint8_t *r = out + 8*i;
        assert(r[0] == 1 && r[1] == coords[i][0]);
        assert((r[2] | ((r[3] & 15) << 8)) == (coords[i][1] >> 3));
        assert(((r[3] >> 4) | (r[4] << 4)) == (coords[i][2] >> 3));
    }
    pthread_mutex_destroy(&x.mu);
}

static void resume_input(void) {
    HvXhci x = {.m = &machine};
    pthread_mutex_init(&x.mu, NULL);
    HvVirtioInput m = {.kind = HV_VINPUT_MOUSE};
    m.vio.m = &machine;
    pthread_mutex_init(&m.mu, NULL);
    hv_virtio_input_send(&m, HV_EV_KEY, HV_BTN_LEFT, 1);
    hv_virtio_input_poll(&m);
    assert(m.head == m.tail && !m.delivered);
    m.vio.status = 4;
    m.vio.q[0].enabled = 1;
    hv_virtio_input_send(&m, HV_EV_KEY, HV_BTN_LEFT, 1);
    hv_virtio_input_poll(&m);
    assert(m.tail - m.head == 1); /* Ready but temporarily out of buffers. */
    for (int i = 0; i < 100; ++i) {
        hv_xhci_key(&x, 0xe4, 1);
        hv_xhci_touch(&x, 1, 0, 300, 600, 4000000);
        hv_xhci_touch(&x, 2, 0, 500, 600, 4000001);
        hv_xhci_touch_button(&x, 1);
        hv_xhci_absolute(&x, 2300, 1700, 1);
        if (i & 1) hv_xhci_absolute_cancel(&x);
        hv_xhci_scroll(&x, 0, 60);
        hv_virtio_input_send(&m, HV_EV_KEY, HV_BTN_LEFT, 1);
        hv_virtio_input_resume_mouse(&m);
        assert(m.tail - m.head == 3);
        assert(m.ring[m.head % HV_VINPUT_RING].code == HV_BTN_LEFT);
        for (uint32_t k = m.head; k != m.tail; k++) assert(!m.ring[k % HV_VINPUT_RING].value);
        hv_xhci_resume_pointer(&x);
        assert(!x.tp_button && !x.abs_state[1] && !x.state[0]);
        assert(x.tp_rtail - x.tp_rhead == 1 && x.abs_tail - x.abs_head == 1);
        const uint8_t *out = (const uint8_t *)guest + 0x2000;
        drain(&x, 0, 2, 8);
        assert(out[0] == 0);
        drain(&x, 1, 2, 64);
        assert(out[0] == 2 && out[1] == 0 && out[7] == 2);
        drain(&x, 2, 2, 8);
        assert(out[0] == 1 && !out[1]);
        hv_xhci_touch(&x, 1, 0, 100, 200, 200);
        hv_xhci_touch(&x, 1, 0, 200, 300, 210);
        hv_xhci_touch(&x, 1, 1, 250, 300, 220);
        hv_xhci_touch_frame(&x, 220);
        hv_xhci_touch(&x, 1, 2, 0, 0, 230);
        drain(&x, 1, 6, 64);
        assert(sample_ms(out + 3*64) == 220 && sample_x(out + 3*64 + 12) == 250);
        assert(out[5*64+7] == 2 && x.tp_rhead == x.tp_rtail);
    }
    pthread_mutex_destroy(&m.mu);
    pthread_mutex_destroy(&x.mu);
    puts("input resume: 100 cycles with interrupted clicks, scrolls and repeated contact IDs passed");
}

static void camera_snapshot(void) {
    uint8_t frame[32] = {0};
    HvXhci saved = {.uvc_streaming = 1, .cam_buf = frame, .cam_cap = sizeof frame,
                    .cam_len = 31, .cam_off = 20, .cam_pkt_rem = 11, .cam_fid = 1};
    saved.state[2] = 4;
    saved.uvc_probe[3] = 2;
    hv_xhci_clear_saved_camera(&saved);
    assert(!saved.cam_buf && !saved.cam_len && !saved.cam_cap && !saved.cam_pkt_rem);
    assert(!saved.cam_off && !saved.cam_fid && !saved.uvc_streaming);
    assert(saved.state[2] == 4 && saved.uvc_probe[3] == 2);
}

int main(void) {
    camera_snapshot();
    assert(!hv_machine_add_ram(&machine, 0x1000, sizeof(guest), guest, 0));
    machine.stats_interval = 1;
    mouse_reports();
    touch_reports();
    paired_scroll();
    first_key();
    login_reconfigure();
    stalled_input();
    saved_input_validation();
    absolute_pointer_reports();
    resume_input();
    hv_machine_free(&machine);
    puts("input delivery: identical mouse events, 3 -> 1 wakes; two-finger movement: one wake, all seven USB reports delivered");
    return 0;
}
