#import "pvg_shared_planes.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        HvPlaneTable *table = [NSMutableDictionary new];
        NSObject *producer = [NSObject new];
        HvSharedPlanes *first = hv_planes_acquire(table, @"tile", producer);
        ((uint64_t *)first->hashes.mutableBytes)[2] = 42;
        for (int i = 0; i < 1024; ++i)
            hv_planes_acquire(table, [@(i) stringValue], [NSObject new]);
        HvSharedPlanes *consumer = hv_planes_acquire(table, @"tile", [NSObject new]);
        assert(consumer == first && consumer->image == producer);
        assert(((uint64_t *)consumer->hashes.bytes)[2] == 42);
        assert(!hv_planes_pending(first));
        uint64_t older = hv_planes_write(first);
        assert(hv_planes_pending(consumer) == older);
        uint64_t newer = hv_planes_write(consumer);
        os_unfair_lock_lock(&first->pixelLock);
        assert(!hv_planes_current(first, older));
        assert(hv_planes_current(first, newer));
        first->pending = NO;
        assert(!hv_planes_current(consumer, newer));
        os_unfair_lock_unlock(&first->pixelLock);
        assert(!hv_planes_pending(consumer));
        hv_planes_release(table, @"tile", producer);
        assert(table[@"tile"] == consumer && consumer->users == 1);
        hv_planes_release(table, @"tile", producer);
        assert(!table[@"tile"]);
        assert(!hv_planes_acquire(table, @"tile", nil));
        NSObject *replacement = [NSObject new];
        hv_planes_acquire(table, @"tile", replacement);
        hv_planes_release(table, @"tile", producer);
        assert(table[@"tile"]->image == replacement);
        hv_planes_release(table, @"tile", replacement);
        for (int i = 0; i < 1024; ++i) {
            NSString *key = [@(i) stringValue];
            hv_planes_release(table, key, table[key]->image);
        }
        assert(table.count == 0);
        puts("Shared plane lifecycle passed: 1025 simultaneous mappings");
    }
    return 0;
}
