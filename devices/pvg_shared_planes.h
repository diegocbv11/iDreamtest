#pragma once
#import <Foundation/Foundation.h>

// Accessed on the serial Metal worker. Retain the producer's image until
// the last mapping goes away, including when a guest reuses a mapping ID.
@interface HvSharedPlanes : NSObject {
@public
    id image;
    NSMutableData *hashes;
    NSUInteger users;
}
@end
@implementation HvSharedPlanes
@end

typedef NSMutableDictionary<NSString *, HvSharedPlanes *> HvPlaneTable;

static inline HvSharedPlanes *hv_planes_acquire(HvPlaneTable *table, NSString *key, id image) {
    HvSharedPlanes *entry = table[key];
    if (!entry && image) {
        entry = [HvSharedPlanes new];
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
