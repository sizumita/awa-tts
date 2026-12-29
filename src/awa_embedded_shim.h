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

namespace awa_emb_math {
static inline float expf_fast(float x) {
    if (x < -80.0f) return 0.0f;
    if (x > 80.0f) return 5.540622e34f;
    float kd = __builtin_floorf(x * 1.44269504f + 0.5f);
    int k = (int)kd;
    float r = x - kd * 0.69314718f;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.04166667f + r * 0.00833333f))));
    uint32_t bits = (uint32_t)(k + 127) << 23;
    float sc; __builtin_memcpy(&sc, &bits, 4);
    return p * sc;
}

static inline float logf_fast(float x) {
    if (x <= 1e-30f) return -69.07755f;
    uint32_t u; __builtin_memcpy(&u, &x, 4);
    int e = (int)((u >> 23) & 0xFFu) - 127;
    u = (u & 0x007FFFFFu) | 0x3F800000u;
    float m; __builtin_memcpy(&m, &u, 4);
    if (m > 1.41421356f) { m *= 0.5f; e++; }
    float t = (m - 1.0f) / (m + 1.0f);
    float t2 = t * t;
    float s = t * (2.0f + t2 * (0.66666667f + t2 * (0.4f + t2 * 0.28571429f)));
    return (float)e * 0.69314718f + s;
}

static inline void sincosf_fast(float x, float& s_out, float& c_out) {
    float kd = __builtin_floorf(x * 0.63661977f + 0.5f);
    int q = ((int)(int32_t)kd) & 3;
    float r = (x - kd * 1.57079637f) + kd * 4.371139e-8f;
    float r2 = r * r;
    float sv = r * (1.0f + r2 * (-0.16666667f + r2 * (0.00833333f - r2 * 0.0001984127f)));
    float cv = 1.0f + r2 * (-0.5f + r2 * (0.04166667f - r2 * 0.0013888889f));
    float a = (q & 1) ? cv : sv;
    float b = (q & 1) ? sv : cv;
    s_out = (q & 2) ? -a : a;
    c_out = ((q + 1) & 2) ? -b : b;
}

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
static inline float sin(float x) { float s, c; awa_emb_math::sincosf_fast(x, s, c); return s; }
static inline float cos(float x) { float s, c; awa_emb_math::sincosf_fast(x, s, c); return c; }
static inline float exp(float x) { return awa_emb_math::expf_fast(x); }
static inline float log(float x) { return awa_emb_math::logf_fast(x); }
static inline float log1p(float x) { return awa_emb_math::logf_fast(1.0f + x); }
static inline float expm1(float x) { return awa_emb_math::expf_fast(x) - 1.0f; }
static inline float pow(float a, float b) { return (a > 0.0f) ? awa_emb_math::expf_fast(b * awa_emb_math::logf_fast(a)) : 0.0f; }
static inline float floor(float x) { return __builtin_floorf(x); }
static inline float sqrt(float x) { return awa_emb_math::sqrtf_fast(x); }
static inline float fabs(float x) { return __builtin_fabsf(x); }
// Double overloads redirect directly to float32 -> ZERO soft-fp64 / libm bloat on ESP32 & Cortex-M!
static inline float sin(double x) { return sin((float)x); }
static inline float cos(double x) { return cos((float)x); }
static inline float exp(double x) { return exp((float)x); }
static inline float log(double x) { return log((float)x); }
static inline float log10(double x) { return log((float)x) * 0.43429448f; }
static inline float log1p(double x) { return log1p((float)x); }
static inline float expm1(double x) { return expm1((float)x); }
static inline float pow(double a, double b) { return pow((float)a, (float)b); }
static inline float floor(double x) { return __builtin_floorf((float)x); }
static inline float sqrt(double x) { return awa_emb_math::sqrtf_fast((float)x); }
static inline float fabs(double x) { return __builtin_fabsf((float)x); }
static inline int abs(int x) { return x < 0 ? -x : x; }
static inline long long llround(float x) { return (long long)(x >= 0.0f ? x + 0.5f : x - 0.5f); }
static inline long long llround(double x) { return llround((float)x); }
} // namespace std
