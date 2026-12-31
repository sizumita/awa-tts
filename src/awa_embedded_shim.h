// Freestanding pure-float32 embedded runtime shim for awa-tts (ZERO libm, ZERO double soft-fp64, ZERO stdio!)
// Designed for ESP32 / ESP32-S3 / ESP32-P4 / ESP32-C3 / STM32 Cortex-M4F/M7/M33 / RP2350.
// Only requires standard C allocator (malloc/realloc/free) + compiler builtins (__builtin_memcpy/memset/sqrtf/floorf/fabsf).
#pragma once
#include <stddef.h>
#include <stdint.h>

extern "C" {
void* malloc(size_t);
void* realloc(void*, size_t);
void  free(void*);
}

// Defined once in awa_hot.cpp
float fast_logf(float x);
float fast_expf(float x);
void fast_sincosf(float x, float& s_out, float& c_out);

namespace awa_emb_math {
static inline float sqrtf_fast(float x) {
    if (x <= 0.0f) return 0.0f;
#if defined(__ARM_FP) || defined(__riscv_flen) || defined(__XTENSA__) || defined(__aarch64__) || defined(__SSE__)
    return __builtin_sqrtf(x);
#else
    // Pure software Newton-Raphson for FPU-less MCUs (ESP32-C3/C6 rv32imc, RP2040 Cortex-M0+)
    uint32_t i; __builtin_memcpy(&i, &x, 4);
    i = 0x5f375a86u - (i >> 1);
    float y; __builtin_memcpy(&y, &i, 4);
    float xh = 0.5f * x;
    y = y * (1.5f - xh * y * y);
    y = y * (1.5f - xh * y * y);
    y = y * (1.5f - xh * y * y);
    return x * y;
#endif
}
} // namespace awa_emb_math

namespace std {
using ::size_t;
using ::malloc;
using ::realloc;
using ::free;
static inline void* memset(void* p, int v, size_t n) { return __builtin_memset(p, v, n); }
static inline void* memcpy(void* d, const void* s, size_t n) { return __builtin_memcpy(d, s, n); }
static inline int memcmp(const void* a, const void* b, size_t n) {
    const unsigned char *pa = (const unsigned char*)a, *pb = (const unsigned char*)b;
    for (size_t i = 0; i < n; i++) if (pa[i] != pb[i]) return (int)pa[i] - (int)pb[i];
    return 0;
}
static inline int strcmp(const char* a, const char* b) {
    while (*a && *a == *b) { a++; b++; }
    return (int)(unsigned char)*a - (int)(unsigned char)*b;
}
static inline float sin(float x) { float s, c; fast_sincosf(x, s, c); return s; }
static inline float cos(float x) { float s, c; fast_sincosf(x, s, c); return c; }
static inline float exp(float x) { return fast_expf(x); }
static inline float log(float x) { return fast_logf(x); }
static inline float log1p(float x) { return fast_logf(1.0f + x); }
static inline float expm1(float x) { return fast_expf(x) - 1.0f; }
static inline float pow(float a, float b) { return (a > 0.0f) ? fast_expf(b * fast_logf(a)) : 0.0f; }
static inline float floor(float x) { return __builtin_floorf(x); }
static inline float sqrt(float x) { return awa_emb_math::sqrtf_fast(x); }
static inline float fabs(float x) { return __builtin_fabsf(x); }
static inline int abs(int x) { return x < 0 ? -x : x; }
static inline int llround(float x) { return (int)(x >= 0.0f ? x + 0.5f : x - 0.5f); }
} // namespace std
