// Freestanding zero-libc, ZERO-JS-import WebAssembly runtime shim for awa-tts & awa-g2p
// Uses native WASM bulk-memory (memory.copy/memory.fill) + f32/f64 builtins (ZERO JS trampolines!)
#pragma once
#include <stddef.h>
#include <stdint.h>

extern "C" {
// Shared two-region bump allocator across translation units (inline vars = single instance in C++20):
//   - Persistent region (for loaded models) + Scratch region (reset on every synthesis call -> ZERO leaks!)
extern unsigned char __heap_base;
inline size_t awa_heap_top = 0;
inline size_t awa_mark = 0;

static inline void awa_heap_init() {
    if (awa_heap_top == 0) awa_heap_top = ((size_t)&__heap_base + 15u) & ~15u;
}
__attribute__((export_name("wasm_mark")))
inline void wasm_mark() { awa_heap_init(); awa_mark = awa_heap_top; }

__attribute__((export_name("wasm_reset")))
inline void wasm_reset() { awa_heap_init(); if (awa_mark) awa_heap_top = awa_mark; }

__attribute__((export_name("wasm_reset_all")))
inline void wasm_reset_all() { awa_heap_top = 0; awa_mark = 0; awa_heap_init(); }

static inline void* awa_malloc(size_t sz) {
    awa_heap_init();
    size_t aligned = (sz + 15u) & ~15u;
    size_t need = awa_heap_top + 16u + aligned;
    size_t cur_bytes = (size_t)__builtin_wasm_memory_size(0) * 65536u;
    if (need > cur_bytes) {
        size_t pages = (need - cur_bytes + 65535u) / 65536u;
        if (__builtin_wasm_memory_grow(0, pages) == (size_t)-1) return nullptr;
    }
    size_t* hdr = (size_t*)awa_heap_top;
    *hdr = sz;
    void* p = (void*)(awa_heap_top + 16u);
    awa_heap_top = need;
    return p;
}

static inline void* awa_realloc(void* old_p, size_t new_sz) {
    if (!old_p) return awa_malloc(new_sz);
    size_t old_sz = *((size_t*)((unsigned char*)old_p - 16u));
    if (new_sz <= old_sz) return old_p;
    void* np = awa_malloc(new_sz);
    if (!np) return nullptr;
    __builtin_memcpy(np, old_p, old_sz);
    return np;
}

static inline void awa_free(void*) {}

__attribute__((export_name("wasm_alloc")))
inline void* wasm_alloc(size_t n) { return awa_malloc(n); }

inline void* memset(void* p, int v, size_t n) { return __builtin_memset(p, v, n); }
inline void* memcpy(void* d, const void* s, size_t n) { return __builtin_memcpy(d, s, n); }
inline int memcmp(const void* a, const void* b, size_t n) {
    const unsigned char *pa = (const unsigned char*)a, *pb = (const unsigned char*)b;
    for (size_t i = 0; i < n; i++) if (pa[i] != pb[i]) return (int)pa[i] - (int)pb[i];
    return 0;
}
inline int strcmp(const char* a, const char* b) {
    while (*a && *a == *b) { a++; b++; }
    return (int)(unsigned char)*a - (int)(unsigned char)*b;
}
} // extern "C"

// Pure-C++ compact elementary math (ZERO WASM->JS imports!)
namespace awa_math {
inline double exp_fast(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) return 1e300;
    double kd = __builtin_floor(x * 1.4426950408889634 + 0.5);
    int k = (int)kd;
    double r = (x - kd * 0.6931471803691238) - kd * 1.9082149292705877e-10;
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666666666666666 +
               r * (0.041666666666666664 + r * (0.008333333333333333 +
               r * (0.001388888888888889 + r * 0.0001984126984126984))))));
    uint64_t bits = (uint64_t)(k + 1023) << 52;
    double scale;
    __builtin_memcpy(&scale, &bits, 8);
    return p * scale;
}

inline double log_fast(double x) {
    if (x <= 0.0) return -1e30;
    uint64_t u;
    __builtin_memcpy(&u, &x, 8);
    int e = (int)((u >> 52) & 0x7FFu) - 1023;
    u = (u & 0x000FFFFFFFFFFFFFULL) | 0x3FF0000000000000ULL;
    double m;
    __builtin_memcpy(&m, &u, 8);
    if (m > 1.4142135623730951) { m *= 0.5; e++; }
    double t = (m - 1.0) / (m + 1.0);
    double t2 = t * t;
    double s = t * (2.0 + t2 * (0.6666666666666666 + t2 * (0.4 + t2 * (0.2857142857142857 +
               t2 * (0.2222222222222222 + t2 * (0.18181818181818182 + t2 * 0.15384615384615385))))));
    return (double)e * 0.6931471805599453 + s;
}

inline void sincos_core(double x, double& s_out, double& c_out) {
    double kd = __builtin_floor(x * 0.6366197723675814 + 0.5);
    int q = ((int)(int64_t)kd) & 3;
    double r = (x - kd * 1.5707963267341256) - kd * 6.077100506506192e-11;
    double r2 = r * r;
    double sv = r * (1.0 + r2 * (-0.16666666666666666 + r2 * (0.008333333333333333 +
                r2 * (-0.0001984126984126984 + r2 * 2.755731922398589e-6))));
    double cv = 1.0 + r2 * (-0.5 + r2 * (0.041666666666666664 +
                r2 * (-0.001388888888888889 + r2 * 2.48015873015873e-5)));
    if (q == 0)      { s_out =  sv; c_out =  cv; }
    else if (q == 1) { s_out =  cv; c_out = -sv; }
    else if (q == 2) { s_out = -sv; c_out = -cv; }
    else             { s_out = -cv; c_out =  sv; }
}
} // namespace awa_math

namespace std {
using ::size_t; using ::memset; using ::memcpy; using ::memcmp; using ::strcmp;
inline void* malloc(size_t n) { return awa_malloc(n); }
inline void* realloc(void* p, size_t n) { return awa_realloc(p, n); }
inline void free(void* p) { awa_free(p); }
inline double sin(double x) { double s, c; awa_math::sincos_core(x, s, c); return s; }
inline double cos(double x) { double s, c; awa_math::sincos_core(x, s, c); return c; }
inline float sin(float x) { double s, c; awa_math::sincos_core((double)x, s, c); return (float)s; }
inline float cos(float x) { double s, c; awa_math::sincos_core((double)x, s, c); return (float)c; }
inline double exp(double x) { return awa_math::exp_fast(x); }
inline double log(double x) { return awa_math::log_fast(x); }
inline double log10(double x) { return awa_math::log_fast(x) * 0.4342944819032518; }
inline double log1p(double x) { return awa_math::log_fast(1.0 + x); }
inline double expm1(double x) { return awa_math::exp_fast(x) - 1.0; }
inline double pow(double a, double b) { return (a > 0.0) ? awa_math::exp_fast(b * awa_math::log_fast(a)) : 0.0; }
inline double floor(double x) { return __builtin_floor(x); }
inline float floor(float x) { return __builtin_floorf(x); }
inline double sqrt(double x) { return __builtin_sqrt(x); }
inline float sqrt(float x) { return __builtin_sqrtf(x); }
inline double fabs(double x) { return __builtin_fabs(x); }
inline float fabs(float x) { return __builtin_fabsf(x); }
inline float exp(float x) { return (float)awa_math::exp_fast((double)x); }
inline float log(float x) { return (float)awa_math::log_fast((double)x); }
inline float log1p(float x) { return (float)awa_math::log_fast(1.0 + (double)x); }
inline float expm1(float x) { return (float)(awa_math::exp_fast((double)x) - 1.0); }
inline int abs(int x) { return x < 0 ? -x : x; }
inline long long llround(double x) { return (long long)(x >= 0.0 ? x + 0.5 : x - 0.5); }
inline long long llround(float x) { return (long long)(x >= 0.0f ? x + 0.5f : x - 0.5f); }
} // namespace std
