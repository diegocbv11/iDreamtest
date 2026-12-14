#ifndef HENGE_FIELD_FOCUS_H
#define HENGE_FIELD_FOCUS_H
#include <stdint.h>

// Only a confirmed, single-use tap ID crosses back to Swift. No field data.
void hv_field_helper(const char *archive);
uint64_t hv_field_tap(void (*confirmed)(uint64_t));
void hv_field_cancel(void);
int hv_field_ready(void);
#endif
