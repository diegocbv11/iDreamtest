#pragma once
#include <stdint.h>
#include <string.h>

/* A page list can be populated after the texture was first bound. Never
   invalidate a previously valid binding just because an entry is absent. */
static inline int hv_surface_pages_changed(const uint32_t *saved, const uint32_t *live, size_t count) {
    if (!live || !saved || !memcmp(saved, live, count * sizeof(*live))) return 0;
    int changed = 0;
    for (size_t i = 0; i < count; ++i) {
        if ((saved[i] & 1) && !(live[i] & 1)) return 0;
        if ((live[i] & 1) && live[i] != saved[i]) changed = 1;
    }
    return changed;
}

static inline void hv_copy_plane(uint8_t *dst, size_t stride, const uint8_t *src, size_t pitch, size_t rows) {
    if (stride == pitch) {
        memcpy(dst, src, rows * pitch);
        return;
    }
    size_t bytes = stride < pitch ? stride : pitch;
    for (size_t y = 0; y < rows; ++y)
        memcpy(dst + y * stride, src + y * pitch, bytes);
}
