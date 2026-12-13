#pragma once
#import <Foundation/Foundation.h>
#include <os/lock.h>

// Accessed on the serial Metal worker. Retain the producer's image until
// the last mapping goes away, including when a guest reuses a mapping ID.
@interface HvSharedPlanes : NSObject {
@public
    id image;
    NSMutableData *hashes;
    NSUInteger users;
    // The Metal worker and GPU completions may use different mappings of
    // this same image. Never hold a global lock across a full frame copy.
    os_unfair_lock pixelLock;
    uint64_t generation;
    BOOL pending;
}
@end
@implementation HvSharedPlanes
@end

// Only clear a pending write after a successful copy of the current
// generation. A second request for the same frame can then be skipped.
static inline uint64_t hv_planes_write(HvSharedPlanes *entry) {
    os_unfair_lock_lock(&entry->pixelLock);
    entry->pending = YES;
    uint64_t gen = ++entry->generation;
    os_unfair_lock_unlock(&entry->pixelLock);
    return gen;
}

static inline uint64_t hv_planes_pending(HvSharedPlanes *entry) {
    os_unfair_lock_lock(&entry->pixelLock);
    uint64_t gen = entry->pending ? entry->generation : 0;
    os_unfair_lock_unlock(&entry->pixelLock);
    return gen;
}

// Called with pixelLock held.
static inline BOOL hv_planes_current(HvSharedPlanes *entry, uint64_t gen) {
    return entry->pending && gen == entry->generation;
}

typedef NSMutableDictionary<NSString *, HvSharedPlanes *> HvPlaneTable;

static inline HvSharedPlanes *hv_planes_acquire(HvPlaneTable *table, NSString *key, id image) {
    HvSharedPlanes *entry = table[key];
    if (!entry && image) {
        entry = [HvSharedPlanes new];
        entry->pixelLock = (os_unfair_lock)OS_UNFAIR_LOCK_INIT;
        entry->image = image;
        entry->hashes = [NSMutableData dataWithLength:4 * sizeof(uint64_t)];
        table[key] = entry;
    }
    if (entry) entry->users++;
    return entry;
}

static inline void hv_planes_release(HvPlaneTable *table, NSString *key, id image) {
    if (!key) return;
    HvSharedPlanes *entry = table[key];
    if (entry && entry->image == image && --entry->users == 0)
        [table removeObjectForKey:key];
}
