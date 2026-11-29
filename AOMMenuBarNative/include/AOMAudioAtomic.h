// AOM 7.28: plain 64-bit atomics for the realtime audio paths. Static inline
// C, so Swift calls them with no object, no protocol witness and no runtime
// call: what an IO thread reads is the word itself.
#ifndef AOM_AUDIO_ATOMIC_H
#define AOM_AUDIO_ATOMIC_H

#include <stdint.h>
#include <stdbool.h>

static inline uint64_t aom_atomic_load_u64(const uint64_t *word) {
    return __atomic_load_n(word, __ATOMIC_ACQUIRE);
}

static inline void aom_atomic_store_u64(uint64_t *word, uint64_t value) {
    __atomic_store_n(word, value, __ATOMIC_RELEASE);
}

/// Returns the new value.
static inline uint64_t aom_atomic_add_u64(uint64_t *word, uint64_t value) {
    return __atomic_add_fetch(word, value, __ATOMIC_ACQ_REL);
}

static inline bool aom_atomic_cas_u64(uint64_t *word, uint64_t expected, uint64_t desired) {
    return __atomic_compare_exchange_n(word, &expected, desired, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
}

#endif
