// Awa-TTS Hot Compute Kernels (compiled with -O3 + SIMD while cold code in awa_tts.cpp uses -Oz!)
// Zero-STL, zero-JS-import, 100% deterministic & bit-faithful to the original 24 kHz vocoder!
#ifndef AWA_VOCODER_TIER
#define AWA_VOCODER_TIER 3
#endif
#ifdef AWA_WASM
#include "awa_wasm_shim.h"
#elif defined(AWA_EMBEDDED)
#include "awa_embedded_shim.h"
#else
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#endif
#include "awa_hot.h"

// MCU builds export the fast math once from this TU; the shim's std::exp/log/sin/cos in awa_tts.cpp link to it.
#ifdef AWA_EMBEDDED
#define AWA_MATH_FN
#else
#define AWA_MATH_FN static inline
#endif

static inline float hot_sqrtf(float x) {
#ifdef AWA_EMBEDDED
    return awa_emb_math::sqrtf_fast(x);
#else
    return __builtin_sqrtf(x);
#endif
}

static constexpr int SR = 24000;
static constexpr int HOP = 256;
static constexpr int N_FFT_H = 512;
static constexpr int N_BINS_H = 257;
static constexpr int N_FFT_N = 256;
static constexpr int N_BINS_N = 129;
static constexpr float PIF = 3.14159265358979323846f;
static constexpr float TWO_PIF = 6.28318530717958647692f;

#if defined(AWA_USE_ARM64_ASM) || defined(AWA_USE_THUMB2_ASM) || \
    defined(AWA_USE_RISCV_ASM) || defined(AWA_USE_XTENSA_ASM) || defined(AWA_USE_X86_64_ASM)
#define AWA_USE_ASM 1
#endif
#if defined(AWA_USE_ARM64_ASM)
#define AWA_ASM_HAS_POLAR 1
#endif

#ifdef AWA_USE_ASM
extern "C" {
void awa_rms_norm_asm(float* x, int T, int D);
void awa_run_stack_d12_asm(const AwaD12Args* args);
#if AWA_VOCODER_TIER == 3
void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s, int M, int half);
void awa_win_mul_asm(float* dst, const float* a, const float* b, int n);
void awa_ola_add_asm(float* dst, const float* a, const float* b, int n);
void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n);
#ifdef AWA_ASM_HAS_POLAR
void awa_polar_4x_asm(const float* lm, const float* ph, float* hr, float* hi, int n4);
#endif
#else
// params = {amp, c0, s0, cw, sw}
void awa_wt_add_harm_asm(float* wt, int n, const float* params);
#endif
}
#endif
#if defined(__wasm_simd128__)
#include <wasm_simd128.h>
static inline void wasm_win_mul(float* __restrict dst, const float* __restrict a, const float* __restrict b, int n) {
    for (int i = 0; i < n; i += 4)
        wasm_v128_store(dst + i, wasm_f32x4_mul(wasm_v128_load(a + i), wasm_v128_load(b + i)));
}
static inline void wasm_ola_add(float* __restrict dst, const float* __restrict a, const float* __restrict b, int n) {
    for (int i = 0; i < n; i += 4)
        wasm_v128_store(dst + i, wasm_f32x4_add(wasm_v128_load(dst + i), wasm_f32x4_mul(wasm_v128_load(a + i), wasm_v128_load(b + i))));
}
static inline void wasm_cmul_inplace(float* __restrict xr, float* __restrict xi,
                                     const float* __restrict hr, const float* __restrict hi, int n) {
    int n4 = n & ~3;
    for (int k = 0; k < n4; k += 4) {
        v128_t a = wasm_v128_load(xr + k), b = wasm_v128_load(xi + k);
        v128_t c = wasm_v128_load(hr + k), d = wasm_v128_load(hi + k);
        wasm_v128_store(xr + k, wasm_f32x4_sub(wasm_f32x4_mul(a, c), wasm_f32x4_mul(b, d)));
        wasm_v128_store(xi + k, wasm_f32x4_add(wasm_f32x4_mul(a, d), wasm_f32x4_mul(b, c)));
    }
    for (int k = n4; k < n; k++) {
        float a = xr[k], b = xi[k];
        xr[k] = a * hr[k] - b * hi[k];
        xi[k] = a * hi[k] + b * hr[k];
    }
}
__attribute__((noinline))
static void wasm_polar_4x(const float* __restrict lm, const float* __restrict ph,
                          float* __restrict hr, float* __restrict hi, int n4) {
    const v128_t v_lo = wasm_f32x4_splat(-80.0f), v_hi = wasm_f32x4_splat(80.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f), v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_iln2 = wasm_f32x4_splat(1.44269504f), v_ln2 = wasm_f32x4_splat(0.69314718f);
    const v128_t v_e3 = wasm_f32x4_splat(0.16666667f), v_e4 = wasm_f32x4_splat(0.04166667f), v_e5 = wasm_f32x4_splat(0.00833333f);
    const v128_t v_2pi = wasm_f32x4_splat(0.63661977f), v_ph = wasm_f32x4_splat(1.57079637f), v_pl = wasm_f32x4_splat(4.371139e-8f);
    const v128_t v_s3 = wasm_f32x4_splat(-0.16666667f), v_s5 = wasm_f32x4_splat(0.00833333f), v_s7 = wasm_f32x4_splat(-0.0001984127f);
    const v128_t v_c2 = wasm_f32x4_splat(-0.5f), v_c4 = wasm_f32x4_splat(0.04166667f), v_c6 = wasm_f32x4_splat(-0.0013888889f);
    const v128_t v_127 = wasm_i32x4_splat(127), v_i1 = wasm_i32x4_splat(1), v_i2 = wasm_i32x4_splat(2), v_i0 = wasm_i32x4_splat(0);
    for (int i = 0; i < n4; i++) {
        v128_t x = wasm_f32x4_min(wasm_f32x4_max(wasm_v128_load(lm + i * 4), v_lo), v_hi);
        v128_t kd = wasm_f32x4_floor(wasm_f32x4_add(wasm_f32x4_mul(x, v_iln2), v_half));
        v128_t k = wasm_i32x4_trunc_sat_f32x4(kd);
        v128_t r = wasm_f32x4_sub(x, wasm_f32x4_mul(kd, v_ln2));
        v128_t p = wasm_f32x4_add(v_e4, wasm_f32x4_mul(r, v_e5));
        p = wasm_f32x4_add(v_e3, wasm_f32x4_mul(r, p));
        p = wasm_f32x4_add(v_half, wasm_f32x4_mul(r, p));
        p = wasm_f32x4_add(v_one, wasm_f32x4_mul(r, p));
        p = wasm_f32x4_add(v_one, wasm_f32x4_mul(r, p));
        v128_t g = wasm_f32x4_mul(p, wasm_i32x4_shl(wasm_i32x4_add(k, v_127), 23));

        v128_t px = wasm_v128_load(ph + i * 4);
        v128_t qd = wasm_f32x4_floor(wasm_f32x4_add(wasm_f32x4_mul(px, v_2pi), v_half));
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(qd);
        v128_t pr = wasm_f32x4_add(wasm_f32x4_sub(px, wasm_f32x4_mul(qd, v_ph)), wasm_f32x4_mul(qd, v_pl));
        v128_t r2 = wasm_f32x4_mul(pr, pr);
        v128_t sv = wasm_f32x4_mul(pr, wasm_f32x4_add(v_one, wasm_f32x4_mul(r2, wasm_f32x4_add(v_s3, wasm_f32x4_mul(r2, wasm_f32x4_add(v_s5, wasm_f32x4_mul(r2, v_s7)))))));
        v128_t cv = wasm_f32x4_add(v_one, wasm_f32x4_mul(r2, wasm_f32x4_add(v_c2, wasm_f32x4_mul(r2, wasm_f32x4_add(v_c4, wasm_f32x4_mul(r2, v_c6))))));
        v128_t m1 = wasm_i32x4_ne(wasm_v128_and(qi, v_i1), v_i0);
        v128_t a = wasm_v128_bitselect(cv, sv, m1);
        v128_t b = wasm_v128_bitselect(sv, cv, m1);
        v128_t s_out = wasm_v128_xor(a, wasm_i32x4_shl(wasm_v128_and(qi, v_i2), 30));
        v128_t c_out = wasm_v128_xor(b, wasm_i32x4_shl(wasm_v128_and(wasm_i32x4_add(qi, v_i1), v_i2), 30));
        wasm_v128_store(hr + i * 4, wasm_f32x4_mul(g, c_out));
        wasm_v128_store(hi + i * 4, wasm_f32x4_mul(g, s_out));
    }
}
#endif

// Pure-float32 fast logf (< 1e-5 relative error, ZERO double / ZERO libm -> ideal for ESP32 & WASM!)
AWA_MATH_FN float fast_logf(float x) {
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

// Branchless SIMD-vectorizable fast expf & sincosf (< 1e-6 relative error!)
AWA_MATH_FN float fast_expf(float x) {
    x = x < -80.0f ? -80.0f : (x > 80.0f ? 80.0f : x);
    float kd = __builtin_floorf(x * 1.44269504f + 0.5f);
    int k = (int)kd;
    float r = x - kd * 0.69314718f;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.04166667f + r * 0.00833333f))));
    uint32_t bits = (uint32_t)(k + 127) << 23;
    float sc; __builtin_memcpy(&sc, &bits, 4);
    return p * sc;
}

AWA_MATH_FN void fast_sincosf(float x, float& s_out, float& c_out) {
    float kd = __builtin_floorf(x * 0.63661977f + 0.5f);
    int q = (int)kd & 3;
    float r = (x - kd * 1.57079637f) + kd * 4.371139e-8f;
    float r2 = r * r;
    float sv = r * (1.0f + r2 * (-0.16666667f + r2 * (0.00833333f - r2 * 0.0001984127f)));
    float cv = 1.0f + r2 * (-0.5f + r2 * (0.04166667f - r2 * 0.0013888889f));
    float a = (q & 1) ? cv : sv;
    float b = (q & 1) ? sv : cv;
    s_out = (q & 2) ? -a : a;
    c_out = ((q + 1) & 2) ? -b : b;
}

static inline int phoneme_spring_cls(int id) {
    if ((id >= 8 && id <= 12) || id == 24 || (id >= 28 && id <= 31) || id == 35 || (id >= 45 && id <= 47)) return 0;
    if (id == 18 || id == 19 || id == 22 || id == 23 || id == 26 || id == 27 || id == 33 || id == 36 ||
        (id >= 38 && id <= 41) || id == 43 || id == 44 || (id >= 49 && id <= 52)) return 2;
    return 1;
}

static const float COART_K[5] = {0.10f, 0.22f, 0.36f, 0.22f, 0.10f};
static const float SPRING_K[3][5] = {
    {0.12f, 0.23f, 0.30f, 0.23f, 0.12f},
    {0.06f, 0.18f, 0.52f, 0.18f, 0.06f},
    {0.02f, 0.10f, 0.76f, 0.10f, 0.02f},
};

// ---------------- 1. SIMD Neural Stack (Pre-transposed + Dead-Neuron Compacted + ReLU Skip) ----------------
void awa_rms_norm(float* __restrict x, int T, int D) {
#ifdef AWA_USE_ASM
    awa_rms_norm_asm(x, T, D);
    return;
#endif
    float invD = 1.0f / (float)D;
    for (int t = 0; t < T; t++) {
        float* __restrict v = x + t * D;
        float s = 0.0f;
        for (int d = 0; d < D; d++) s += v[d] * v[d];
        float inv = 1.0f / hot_sqrtf(s * invD + 1.2e-7f);
        for (int d = 0; d < D; d++) v[d] *= inv;
    }
}

void awa_run_stack(float* __restrict h, float* __restrict r_buf,
                   int T, int D, int H_act, int ksz,
                   int loop_off, int loops, int n_loops,
                   const float* __restrict gb,
                   const float* __restrict dw_T,
                   const float* __restrict w1_T,
                   const float* __restrict w2) {
#if defined(AWA_USE_ASM) && defined(AWA_ONLY_A26)
    (void)D;
    AwaD12Args args = {h, r_buf, gb, dw_T, w1_T, w2, T, H_act, ksz, loop_off, loops, n_loops};
    awa_run_stack_d12_asm(&args);
    return;
#else
#ifdef AWA_USE_ASM
    if (D == 12) {
        AwaD12Args args = {h, r_buf, gb, dw_T, w1_T, w2, T, H_act, ksz, loop_off, loops, n_loops};
        awa_run_stack_d12_asm(&args);
        return;
    }
#endif
    const int hk = ksz >> 1;
    const float invD = 1.0f / (float)D;
    float ct[32];

    for (int l = 0; l < loops; l++) {
        const int dil = 1 << (l % 3);
        const float* __restrict g = gb + (loop_off + l) * D;
        const float* __restrict b = gb + (n_loops + loop_off + l) * D;
        float g1[32];
        for (int d = 0; d < D; d++) g1[d] = 1.0f + g[d];

        for (int t = 0; t < T; t++) {
            const float* __restrict ht = h + t * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += ht[d] * ht[d];
            float inv = 1.0f / hot_sqrtf(s * invD + 1.2e-7f);
            float* __restrict rt = r_buf + t * D;
            for (int d = 0; d < D; d++) rt[d] = ht[d] * (inv * g1[d]) + b[d];
        }

        for (int t = 0; t < T; t++) {
            for (int d = 0; d < D; d++) ct[d] = 0.0f;
            for (int j = 0; j < ksz; j++) {
                int s = t + (j - hk) * dil;
                if ((unsigned)s < (unsigned)T) {
                    const float* __restrict rs = r_buf + s * D;
                    const float* __restrict dwj = dw_T + j * D;
                    for (int d = 0; d < D; d++) ct[d] += rs[d] * dwj[d];
                }
            }
            float* __restrict ht = h + t * D;
            for (int j = 0; j < H_act; j++) {
                const float* __restrict w1j = w1_T + j * D;
                float acc = 0.0f;
                for (int d = 0; d < D; d++) acc += ct[d] * w1j[d];
                if (acc > 0.0f) {
                    const float* __restrict w2j = w2 + j * D;
                    for (int d = 0; d < D; d++) ht[d] += acc * w2j[d];
                }
            }
        }
    }
    awa_rms_norm(h, T, D);
#endif
}

// ---------------- 2. Unified Fast Post-Processing (Edge-Only Cosine Fade + Float Chunk RMS) ----------------
__attribute__((noinline))
static void postprocess_level(float* __restrict out, int n_samp, int end0, int end1, float* __restrict pcm_out) {
    float a = (float)(end0 * HOP) * 0.25f; if (a < 1.0f) a = 1.0f;
    float b = (float)(end1 * HOP) * 0.25f; if (b < 1.0f) b = 1.0f;
    // Fade-in ONLY on [0 .. 2*a) (zero cos() calls on the 98% interior!)
    int n_in = (int)(2.0f * a) + 1;
    if (n_in > n_samp) n_in = n_samp;
    float inv_a = 1.0f / a;
    for (int i = 0; i < n_in; i++) {
        float t1 = ((float)i - a) * inv_a;
        if (t1 <= 0.0f) { out[i] = 0.0f; }
        else if (t1 < 1.0f) {
            float sv, cv; fast_sincosf(PIF * t1, sv, cv);
            out[i] *= (0.5f - 0.5f * cv);
        }
    }
    // Fade-out ONLY on [n_samp - 2*b .. n_samp)
    int n_out_start = n_samp - (int)(2.0f * b) - 1;
    if (n_out_start < 0) n_out_start = 0;
    float inv_b = 1.0f / b;
    for (int i = n_out_start; i < n_samp; i++) {
        float t2 = ((float)n_samp - b - (float)i) * inv_b;
        if (t2 <= 0.0f) { out[i] = 0.0f; }
        else if (t2 < 1.0f) {
            float sv, cv; fast_sincosf(PIF * t2, sv, cv);
            out[i] *= (0.5f - 0.5f * cv);
        }
    }

    int nc = n_samp / 480;
    float* dbs = (float*)std::malloc((size_t)(nc > 0 ? nc : 1) * sizeof(float));
    float top = -1e9f;
    for (int c = 0; c < nc; c++) {
        const float* __restrict seg = out + c * 480;
        float s = 0.0f;
        for (int k = 0; k < 480; k++) s += seg[k] * seg[k];
        float db = 4.3429448f * fast_logf(s * (1.0f / 480.0f) + 1e-10f);
        dbs[c] = db;
        if (db > top) top = db;
    }
    float msum = 0.0f; int mcnt = 0;
    float thresh = top - 25.0f;
    for (int c = 0; c < nc; c++) if (dbs[c] > thresh) { msum += dbs[c]; mcnt++; }
    std::free(dbs);

    float mean_db = mcnt ? (msum / (float)mcnt) : -100.0f;
    float g = fast_expf((-18.0f - mean_db) * 0.1151292546f); // ln(10)/20
    if (g < 0.5f) g = 0.5f; else if (g > 2.5f) g = 2.5f;

    float pk = 0.0f;
    for (int i = 0; i < n_samp; i++) {
        float v = out[i] * g;
        out[i] = v;
        float av = __builtin_fabsf(v);
        if (av > pk) pk = av;
    }
    float sc = (pk > 0.97f) ? (0.97f / pk) : 1.0f;
    for (int i = 0; i < n_samp; i++) {
        float v = out[i] * sc;
        pcm_out[i] = v < -0.99f ? -0.99f : (v > 0.99f ? 0.99f : v);
    }
}

#if AWA_VOCODER_TIER == 3
// ---------------- 3A. Tier 3 SIMD Spectrum Projection ----------------
void awa_project_spec_coart(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                            int T, int D, int ch, int cn,
                            const float* __restrict out_v_T, const float* __restrict out_n_T,
                            const float* __restrict mcep_mean,
                            const float* __restrict prior_sh64, const float* __restrict prior_sn32,
                            const float alpha_prior[2], bool has_spring_prior,
                            const float* __restrict Bh64, const float* __restrict Bn32,
                            const int* __restrict hi0, const float* __restrict hfr,
                            const int* __restrict ni0, const float* __restrict nfr,
                            float* __restrict spec_h, float* __restrict spec_n) {
    float zh[32], zn[16], sh64[64], sn32[32];
    const float ap0 = alpha_prior[0], ap1 = alpha_prior[1];

    for (int t = 0; t < T; t++) {
        const float* __restrict hdt = hd + t * D;
        for (int k = 0; k < ch; k++) {
            const float* __restrict wk = out_v_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            zh[k] = s + mcep_mean[k];
        }
        for (int k = 0; k < cn; k++) {
            const float* __restrict wk = out_n_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            zn[k] = s + mcep_mean[ch + k];
        }
        int f0 = ids[ix[t > 1 ? t - 2 : 0]];
        int f1 = ids[ix[t > 0 ? t - 1 : 0]];
        int f2 = ids[ix[t]];
        int f3 = ids[ix[t + 1 < T ? t + 1 : T - 1]];
        int f4 = ids[ix[t + 2 < T ? t + 2 : T - 1]];
        const float* ck = has_spring_prior ? SPRING_K[phoneme_spring_cls(f2)] : COART_K;

        const float *p0 = prior_sh64 + f0 * 64, *p1 = prior_sh64 + f1 * 64, *p2 = prior_sh64 + f2 * 64,
                    *p3 = prior_sh64 + f3 * 64, *p4 = prior_sh64 + f4 * 64;
        const float c0 = ap0 * ck[0], c1 = ap0 * ck[1], c2 = ap0 * ck[2], c3 = ap0 * ck[3], c4 = ap0 * ck[4];
        for (int m = 0; m < 64; m++) sh64[m] = c0 * p0[m] + c1 * p1[m] + c2 * p2[m] + c3 * p3[m] + c4 * p4[m];
        for (int k = 0; k < ch; k++) {
            float z = zh[k];
            const float* __restrict bk = Bh64 + k * 64;
            for (int m = 0; m < 64; m++) sh64[m] += z * bk[m];
        }

        const float *q0 = prior_sn32 + f0 * 32, *q1 = prior_sn32 + f1 * 32, *q2 = prior_sn32 + f2 * 32,
                    *q3 = prior_sn32 + f3 * 32, *q4 = prior_sn32 + f4 * 32;
        const float d0 = ap1 * ck[0], d1 = ap1 * ck[1], d2 = ap1 * ck[2], d3 = ap1 * ck[3], d4 = ap1 * ck[4];
        for (int m = 0; m < 32; m++) sn32[m] = d0 * q0[m] + d1 * q1[m] + d2 * q2[m] + d3 * q3[m] + d4 * q4[m];
        for (int k = 0; k < cn; k++) {
            float z = zn[k];
            const float* __restrict bk = Bn32 + k * 32;
            for (int m = 0; m < 32; m++) sn32[m] += z * bk[m];
        }

        float* __restrict sh = spec_h + (size_t)t * N_BINS_H;
        for (int b = 0; b < N_BINS_H; b++) {
            int i0 = hi0[b]; sh[b] = sh64[i0] + (sh64[i0 + 1] - sh64[i0]) * hfr[b];
        }
        float* __restrict sn = spec_n + (size_t)t * N_BINS_N;
        for (int b = 0; b < N_BINS_N; b++) {
            int j0 = ni0[b]; sn[b] = sn32[j0] + (sn32[j0 + 1] - sn32[j0]) * nfr[b];
        }
    }
}

#ifndef AWA_ONLY_A26
void awa_project_spec_mcep(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                           int T, int D, int ch, int cn,
                           const float* __restrict out_v_T, const float* __restrict out_n_T,
                           const float* __restrict mcep_mean,
                           const float* __restrict prior_h, const float* __restrict prior_n,
                           const float alpha_prior[2], bool has_prior,
                           const float* __restrict Bh, const float* __restrict Bn,
                           float* __restrict spec_h, float* __restrict spec_n) {
    float zh[32], zn[16];
    const float ap0 = alpha_prior[0], ap1 = alpha_prior[1];
    for (int t = 0; t < T; t++) {
        const float* __restrict hdt = hd + t * D;
        int fid = ids[ix[t]];
        for (int k = 0; k < ch; k++) {
            const float* __restrict wk = out_v_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            zh[k] = s + mcep_mean[k] + (has_prior ? ap0 * prior_h[fid * ch + k] : 0.0f);
        }
        for (int k = 0; k < cn; k++) {
            const float* __restrict wk = out_n_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            zn[k] = s + mcep_mean[ch + k] + (has_prior ? ap1 * prior_n[fid * cn + k] : 0.0f);
        }
        float* __restrict sh = spec_h + (size_t)t * N_BINS_H;
        const float z0 = zh[0];
        for (int b = 0; b < N_BINS_H; b++) sh[b] = z0;
        for (int k = 1; k < ch; k++) {
            float z = zh[k];
            const float* __restrict bk = Bh + k * N_BINS_H;
            for (int b = 0; b < N_BINS_H; b++) sh[b] += z * bk[b];
        }
        float* __restrict sn = spec_n + (size_t)t * N_BINS_N;
        const float n0 = zn[0];
        for (int b = 0; b < N_BINS_N; b++) sn[b] = n0;
        for (int k = 1; k < cn; k++) {
            float z = zn[k];
            const float* __restrict bk = Bn + k * N_BINS_N;
            for (int b = 0; b < N_BINS_N; b++) sn[b] += z * bk[b];
        }
    }
}
#endif

// ---------------- 3B. Ultra-Fast Single-Path Branchless Real-FFT (Unrolled Len-2 & Len-4 Stages!) ----------------
struct RealFFTPlan {
    int N, M;
    float invM;
    uint16_t bitrev[256];
    float tw_r[256], tw_i[256];
    float rtw_r[256], rtw_i[256];

    __attribute__((noinline))
    void init(int n) {
        N = n; M = n >> 1; invM = 1.0f / (float)M;
        int bits = 0; for (int t = M; t > 1; t >>= 1) bits++;
        for (int i = 0; i < M; i++) {
            int r = 0, x = i;
            for (int b = 0; b < bits; b++) { r = (r << 1) | (x & 1); x >>= 1; }
            bitrev[i] = (uint16_t)r;
        }
        for (int k = 0; k < M; k++) {
            float ang = -TWO_PIF * (float)k * invM;
            fast_sincosf(ang, tw_i[k], tw_r[k]);
            float rang = -TWO_PIF * (float)k * (0.5f * invM);
            fast_sincosf(rang, rtw_i[k], rtw_r[k]);
        }
    }

    // Single branchless forward complex FFT: unrolled len=2 & len=4 (ZERO multiplies!) + unit-stride butterflies
    __attribute__((noinline))
    void cfft_fwd(float* __restrict re, float* __restrict im) const {
        for (int i = 0; i < M; i++) {
            int j = bitrev[i];
            if (i < j) {
                float tr = re[i]; re[i] = re[j]; re[j] = tr;
                float ti = im[i]; im[i] = im[j]; im[j] = ti;
            }
        }
        // Fused Stage 1 (len=2) + Stage 2 (len=4): ZERO multiplications!
        for (int i = 0; i < M; i += 4) {
            float r0 = re[i],     i0 = im[i];
            float r1 = re[i + 1], i1 = im[i + 1];
            float r2 = re[i + 2], i2 = im[i + 2];
            float r3 = re[i + 3], i3 = im[i + 3];
            float a0r = r0 + r1, a0i = i0 + i1;
            float a1r = r0 - r1, a1i = i0 - i1;
            float a2r = r2 + r3, a2i = i2 + i3;
            float a3r = r2 - r3, a3i = i2 - i3;
            // w(4,1) = -i => (a3r + i*a3i)*(-i) = a3i - i*a3r
            re[i]     = a0r + a2r; im[i]     = a0i + a2i;
            re[i + 2] = a0r - a2r; im[i + 2] = a0i - a2i;
            re[i + 1] = a1r + a3i; im[i + 1] = a1i - a3r;
            re[i + 3] = a1r - a3i; im[i + 3] = a1i + a3r;
        }
        // Stages len = 8 .. M (contiguous stage twiddles for SIMD vectorization!)
        for (int len = 8; len <= M; len <<= 1) {
            const int half = len >> 1;
            const int step = M / len;
            float wr_s[128], wi_s[128];
            for (int j = 0, tw = 0; j < half; j++, tw += step) {
                wr_s[j] = tw_r[tw];
                wi_s[j] = tw_i[tw];
            }
#ifdef AWA_USE_ASM
            awa_cfft_stage_asm(re, im, wr_s, wi_s, M, half);
#elif defined(__wasm_simd128__)
            for (int i = 0; i < M; i += len) {
                float* __restrict ru = re + i; float* __restrict iu = im + i;
                float* __restrict rv = ru + half; float* __restrict iv = iu + half;
                for (int j = 0; j < half; j += 4) {
                    v128_t wr = wasm_v128_load(wr_s + j), wi = wasm_v128_load(wi_s + j);
                    v128_t vr = wasm_v128_load(rv + j),   vi = wasm_v128_load(iv + j);
                    v128_t tr = wasm_f32x4_sub(wasm_f32x4_mul(vr, wr), wasm_f32x4_mul(vi, wi));
                    v128_t ti = wasm_f32x4_add(wasm_f32x4_mul(vr, wi), wasm_f32x4_mul(vi, wr));
                    v128_t ur = wasm_v128_load(ru + j),   ui = wasm_v128_load(iu + j);
                    wasm_v128_store(rv + j, wasm_f32x4_sub(ur, tr));
                    wasm_v128_store(iv + j, wasm_f32x4_sub(ui, ti));
                    wasm_v128_store(ru + j, wasm_f32x4_add(ur, tr));
                    wasm_v128_store(iu + j, wasm_f32x4_add(ui, ti));
                }
            }
#else
            for (int i = 0; i < M; i += len) {
                float* __restrict ru = re + i;
                float* __restrict iu = im + i;
                float* __restrict rv = ru + half;
                float* __restrict iv = iu + half;
                for (int j = 0; j < half; j++) {
                    float wr = wr_s[j], wi = wi_s[j];
                    float vr = rv[j], vi = iv[j];
                    float tr = vr * wr - vi * wi;
                    float ti = vr * wi + vi * wr;
                    float ur = ru[j], ui = iu[j];
                    rv[j] = ur - tr; iv[j] = ui - ti;
                    ru[j] = ur + tr; iu[j] = ui + ti;
                }
            }
#endif
        }
    }

    __attribute__((noinline))
    void rfft(const float* __restrict in, float* __restrict out_r, float* __restrict out_i) const {
        float zr[256], zi[256];
        for (int k = 0; k < M; k++) { zr[k] = in[2 * k]; zi[k] = in[2 * k + 1]; }
        cfft_fwd(zr, zi);
        out_r[0] = zr[0] + zi[0]; out_i[0] = 0.0f;
        out_r[M] = zr[0] - zi[0]; out_i[M] = 0.0f;
        for (int k = 1; k < M; k++) {
            int mk = M - k;
            float er = 0.5f * (zr[k] + zr[mk]), ei = 0.5f * (zi[k] - zi[mk]);
            float or_ = 0.5f * (zi[k] + zi[mk]), oi = 0.5f * (zr[mk] - zr[k]);
            float wr = rtw_r[k], wi = rtw_i[k];
            out_r[k] = er + (or_ * wr - oi * wi);
            out_i[k] = ei + (or_ * wi + oi * wr);
        }
    }

    // Inverse RFFT using conjugate symmetry -> calls ONE branchless cfft_fwd!
    __attribute__((noinline))
    void irfft(const float* __restrict in_r, const float* __restrict in_i, float* __restrict out) const {
        float zr[256], zi[256];
        zr[0] = 0.5f * (in_r[0] + in_r[M]);
        zi[0] = -0.5f * (in_r[0] - in_r[M]); // conjugated!
        for (int k = 1; k < M; k++) {
            int mk = M - k;
            float er = 0.5f * (in_r[k] + in_r[mk]), ei = 0.5f * (in_i[k] - in_i[mk]);
            float dr = 0.5f * (in_r[k] - in_r[mk]), di = 0.5f * (in_i[k] + in_i[mk]);
            float wr = rtw_r[k], wi = -rtw_i[k];
            float or_ = dr * wr - di * wi, oi = dr * wi + di * wr;
            zr[k] = er - oi;
            zi[k] = -(ei + or_); // conjugated!
        }
        cfft_fwd(zr, zi);
        const float s = invM;
        for (int k = 0; k < M; k++) {
            out[2 * k]     =  zr[k] * s;
            out[2 * k + 1] = -zi[k] * s;
        }
    }

    // Fast Hilbert minimum-phase transform (exploits zero imaginary input -> skips half of unpack!)
    __attribute__((noinline))
    void minphase_phase(const float* __restrict logmag, float* __restrict lm, float* __restrict ci_out) const {
        for (int k = 0; k <= M; k++) {
            float v = logmag[k];
            lm[k] = v < -14.0f ? -14.0f : (v > 6.0f ? 6.0f : v);
        }
        float zr[256], zi[256], cep[512];
        zr[0] = 0.5f * (lm[0] + lm[M]);
        zi[0] = -0.5f * (lm[0] - lm[M]);
        for (int k = 1; k < M; k++) {
            int mk = M - k;
            float er = 0.5f * (lm[k] + lm[mk]);
            float dr = 0.5f * (lm[k] - lm[mk]);
            float wr = rtw_r[k], wi = -rtw_i[k];
            zr[k] = er - dr * wi;
            zi[k] = -(dr * wr);
        }
        cfft_fwd(zr, zi);
        const float s = invM, s2 = 2.0f * invM;
        cep[0] = zr[0] * s;
        cep[1] = -zi[0] * s2;
        for (int k = 1; k < (M >> 1); k++) {
            cep[2 * k]     =  zr[k] * s2;
            cep[2 * k + 1] = -zi[k] * s2;
        }
        cep[M] = zr[M >> 1] * s;
        for (int k = M + 1; k < N; k++) cep[k] = 0.0f;

        // Forward RFFT -> only need imaginary part ci_out!
        for (int k = 0; k < M; k++) { zr[k] = cep[2 * k]; zi[k] = cep[2 * k + 1]; }
        cfft_fwd(zr, zi);
        ci_out[0] = 0.0f; ci_out[M] = 0.0f;
        for (int k = 1; k < M; k++) {
            int mk = M - k;
            float ei = 0.5f * (zi[k] - zi[mk]);
            float or_ = 0.5f * (zi[k] + zi[mk]), oi = 0.5f * (zr[mk] - zr[k]);
            ci_out[k] = ei + (or_ * rtw_i[k] + oi * rtw_r[k]);
        }
    }

    __attribute__((noinline))
    void minphase_resp(const float* __restrict logmag, float* __restrict hr, float* __restrict hi) const {
        float lm[257], ci[257];
        minphase_phase(logmag, lm, ci);
#ifdef AWA_ASM_HAS_POLAR
        awa_polar_4x_asm(lm, ci, hr, hi, M >> 2);
        hr[M] = fast_expf(lm[M]);
#elif defined(__wasm_simd128__)
        wasm_polar_4x(lm, ci, hr, hi, M >> 2);
        hr[M] = fast_expf(lm[M]);
#else
        for (int k = 0; k <= M; k++) {
            float g = fast_expf(lm[k]);
            float s, c; fast_sincosf(ci[k], s, c);
            hr[k] = g * c;
            hi[k] = g * s;
        }
#endif
        hi[0] = 0.0f; hi[M] = 0.0f;
    }
};

// ---------------- 3C. Tier 3 HQ Vocoder (ZERO wsum, 2-sincos Pulse, CLT-4 White Noise!) ----------------
void awa_vocode_tier3(const float* __restrict logf0, const float* __restrict spec_h, const float* __restrict spec_n,
                      int T, const float* __restrict phase, int n_phase, int end0, int end1,
                      float* __restrict pcm_out) {
    static bool plans_inited = false;
    static RealFFTPlan plan_h, plan_n;
    static float win_h[N_FFT_H], win_h_out[N_FFT_H], win_n[N_FFT_N], win_n_out[N_FFT_N];
    if (!plans_inited) {
        plan_h.init(N_FFT_H); plan_n.init(N_FFT_N);
        constexpr float INV_W2 = 2.0f / 3.0f; // Exact Hann 75% OLA sum(w^2) == 1.5!
        for (int i = 0; i < N_FFT_H; i++) {
            float sv, cv; fast_sincosf(TWO_PIF * (float)i * (1.0f / (float)N_FFT_H), sv, cv);
            float w = 0.5f - 0.5f * cv;
            win_h[i] = w; win_h_out[i] = w * INV_W2;
        }
        for (int i = 0; i < N_FFT_N; i++) {
            float sv, cv; fast_sincosf(TWO_PIF * (float)i * (1.0f / (float)N_FFT_N), sv, cv);
            float w = 0.5f - 0.5f * cv;
            win_n[i] = w; win_n_out[i] = w * INV_W2;
        }
        plans_inited = true;
    }

    const int n_samp = T * HOP;
    // Single scratch allocation for f0_log + pad + acc (zero wsum!)
    const int h_h = N_FFT_H >> 1;
    const int nhf = n_samp / 128 + 3;
    const int pad_len = nhf * 128 + N_FFT_H + h_h;
    const int acc_len = n_samp + 2 * N_FFT_H;
    float* work = (float*)std::malloc((size_t)(T + pad_len + acc_len) * sizeof(float));
    float* __restrict f0_hz = work;
    float* __restrict pad   = f0_hz + T;
    float* __restrict acc   = pad + pad_len;

    for (int t = 0; t < T; t++) {
        float hz = 200.0f * fast_expf(logf0[t]);
        if (hz < 50.0f) hz = 50.0f; else if (hz > 1100.0f) hz = 1100.0f;
        f0_hz[t] = hz;
    }

    // 1. Glottal pulse written directly into pad[h_h .. h_h + n_samp) (ZERO extra pulse buffer + 2-sincos trig identity!)
    std::memset(pad, 0, (size_t)h_h * sizeof(float));
    std::memset(pad + h_h + n_samp, 0, (size_t)(pad_len - h_h - n_samp) * sizeof(float));
    float* __restrict pulse = pad + h_h;
    float ph = 0.0f;
    constexpr float INV_SR = 1.0f / (float)SR;
    constexpr float NYQ_H = 0.47f * (float)SR;
    for (int t = 0; t < T; t++) {
        float fa = f0_hz[t], fb = f0_hz[t + 1 < T ? t + 1 : T - 1];
        float f = fa;
        float fr = fast_expf(fast_logf(fb / fa) * (1.0f / (float)HOP));
        float* __restrict pt = pulse + t * HOP;
        for (int j = 0; j < HOP; j++) {
            ph += f * INV_SR;
            if (ph >= 1.0f) ph -= 1.0f;
            float th = TWO_PIF * ph;
            float h = NYQ_H / f; if (h < 1.0f) h = 1.0f;
            float nh = __builtin_floorf(h);
            float s0, c0, s1, c1;
            fast_sincosf(th * 0.5f, s0, c0);
            fast_sincosf((nh + 0.5f) * th, s1, c1);
            // Exact trig identity: cos((nh + 1)*th) = cos((nh+0.5)*th + 0.5*th) = c1*c0 - s1*s0!
            float c2 = c1 * c0 - s1 * s0;
            float d = 2.0f * s0;
            float s = (__builtin_fabsf(d) < 1e-6f) ? nh : (s1 / d - 0.5f);
            pt[j] = (s + (h - nh) * c2) * hot_sqrtf(2.0f / h);
            f *= fr;
        }
    }

    // Constant anti-causal glottal phase spectrum
    float extra_ph[N_BINS_H];
    std::memset(extra_ph, 0, sizeof(extra_ph));
    for (int i = 0; i < n_phase; i++) {
        float val = 2.0f * phase[i] / (1.0f + (float)(i + 1) * 0.25f);
        float step = TWO_PIF * (float)(i + 1) * (1.0f / (float)N_FFT_H);
        for (int k = 1; k < N_BINS_H - 1; k++) {
            float sv, cv; fast_sincosf(step * (float)k, sv, cv);
            extra_ph[k] += val * sv;
        }
    }

    // 2. Harmonic OLA (N=512, hop=128) — ZERO wsum, exact pre-scaled win_h_out!
    std::memset(acc, 0, (size_t)acc_len * sizeof(float));
    {
        float lm_cur[N_BINS_H], ph_cur[N_BINS_H], lm_nxt[N_BINS_H], ph_nxt[N_BINS_H];
        int cur_t = -1, nxt_t = -1;
        float xw[N_FFT_H], xr[N_BINS_H], xi[N_BINS_H], hr[N_BINS_H], hi[N_BINS_H], yw[N_FFT_H];

        for (int j = 0; j < nhf; j++) {
            int s = j < 2 * T - 1 ? j : 2 * T - 1;
            int p = s >> 1, q = ((s + 1) >> 1) < T - 1 ? ((s + 1) >> 1) : T - 1;
            if (p != cur_t) {
                if (p == nxt_t) {
                    __builtin_memcpy(lm_cur, lm_nxt, sizeof(lm_cur));
                    __builtin_memcpy(ph_cur, ph_nxt, sizeof(ph_cur));
                } else {
                    plan_h.minphase_phase(spec_h + (size_t)p * N_BINS_H, lm_cur, ph_cur);
                }
                cur_t = p;
            }
            if (q == p) {
#if defined(AWA_ASM_HAS_POLAR) || defined(__wasm_simd128__)
                float ph_tot[N_BINS_H];
                for (int k = 0; k < N_BINS_H; k++) ph_tot[k] = ph_cur[k] + extra_ph[k];
#ifdef AWA_ASM_HAS_POLAR
                awa_polar_4x_asm(lm_cur, ph_tot, hr, hi, N_FFT_H >> 3);
#else
                wasm_polar_4x(lm_cur, ph_tot, hr, hi, N_FFT_H >> 3);
#endif
                hr[h_h] = fast_expf(lm_cur[h_h]);
#else
                for (int k = 0; k < N_BINS_H; k++) {
                    float g = fast_expf(lm_cur[k]);
                    float sv, cv; fast_sincosf(ph_cur[k] + extra_ph[k], sv, cv);
                    hr[k] = g * cv; hi[k] = g * sv;
                }
#endif
            } else {
                if (q != nxt_t) {
                    plan_h.minphase_phase(spec_h + (size_t)q * N_BINS_H, lm_nxt, ph_nxt);
                    nxt_t = q;
                }
#if defined(AWA_ASM_HAS_POLAR) || defined(__wasm_simd128__)
                float lm_mid[N_BINS_H], ph_mid[N_BINS_H];
                for (int k = 0; k < N_BINS_H; k++) {
                    lm_mid[k] = 0.5f * (lm_cur[k] + lm_nxt[k]);
                    ph_mid[k] = 0.5f * (ph_cur[k] + ph_nxt[k]) + extra_ph[k];
                }
#ifdef AWA_ASM_HAS_POLAR
                awa_polar_4x_asm(lm_mid, ph_mid, hr, hi, N_FFT_H >> 3);
#else
                wasm_polar_4x(lm_mid, ph_mid, hr, hi, N_FFT_H >> 3);
#endif
                hr[h_h] = fast_expf(lm_mid[h_h]);
#else
                for (int k = 0; k < N_BINS_H; k++) {
                    float g = fast_expf(0.5f * (lm_cur[k] + lm_nxt[k]));
                    float sv, cv; fast_sincosf(0.5f * (ph_cur[k] + ph_nxt[k]) + extra_ph[k], sv, cv);
                    hr[k] = g * cv; hi[k] = g * sv;
                }
#endif
            }
            hi[0] = 0.0f; hi[h_h] = 0.0f;

            const int at = j * 128;
            const float* __restrict px = pad + at;
#ifdef AWA_USE_ASM
            awa_win_mul_asm(xw, px, win_h, N_FFT_H);
            plan_h.rfft(xw, xr, xi);
            awa_cmul_inplace_asm(xr, xi, hr, hi, N_BINS_H);
            xi[0] = 0.0f; xi[h_h] = 0.0f;
            plan_h.irfft(xr, xi, yw);
            awa_ola_add_asm(acc + at, yw, win_h_out, N_FFT_H);
#elif defined(__wasm_simd128__)
            wasm_win_mul(xw, px, win_h, N_FFT_H);
            plan_h.rfft(xw, xr, xi);
            wasm_cmul_inplace(xr, xi, hr, hi, N_BINS_H);
            xi[0] = 0.0f; xi[h_h] = 0.0f;
            plan_h.irfft(xr, xi, yw);
            wasm_ola_add(acc + at, yw, win_h_out, N_FFT_H);
#else
            for (int i = 0; i < N_FFT_H; i++) xw[i] = px[i] * win_h[i];
            plan_h.rfft(xw, xr, xi);
            for (int k = 0; k < N_BINS_H; k++) {
                float a = xr[k], b = xi[k];
                xr[k] = a * hr[k] - b * hi[k];
                xi[k] = a * hi[k] + b * hr[k];
            }
            xi[0] = 0.0f; xi[h_h] = 0.0f;
            plan_h.irfft(xr, xi, yw);
            float* __restrict pa = acc + at;
            for (int i = 0; i < N_FFT_H; i++) pa[i] += yw[i] * win_h_out[i];
#endif
        }
    }

    // 3. Noise OLA (N=256, hop=64) — CLT-4 SplitMix64 Gaussian (ZERO log/sqrt/sincos!) & direct accumulation into acc!
    {
        const int h_n = N_FFT_N >> 1;
        const int nnf = n_samp / 64 + 3;
        std::memset(pad, 0, (size_t)h_n * sizeof(float));
        std::memset(pad + h_n + n_samp, 0, (size_t)(nnf * 64 + N_FFT_N - n_samp) * sizeof(float));
        float* __restrict nsrc = pad + h_n;
        uint64_t st = 0;
        // 4 signed 16-bit uniforms summed -> exact mean 0, variance = 4*(65536^2/12) -> scale = sqrt(3/4)/32768!
        constexpr float CLT4_SCALE = 2.642902e-5f;
        for (int i = 0; i < n_samp; i++) {
            st += 0x9E3779B97F4A7C15ULL;
            uint64_t z = st;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
            z ^= (z >> 31);
            int sum4 = (int)(int16_t)z + (int)(int16_t)(z >> 16) + (int)(int16_t)(z >> 32) + (int)(int16_t)(z >> 48);
            nsrc[i] = (float)sum4 * CLT4_SCALE;
        }

        // Accumulate directly into acc + (h_h - h_n) so output aligns at acc[h_h .. h_h + n_samp)!
        float* __restrict acc_n = acc + (h_h - h_n);
        float xw[N_FFT_N], xr[N_BINS_N], xi[N_BINS_N], hr[N_BINS_N], hi[N_BINS_N], yw[N_FFT_N];
        int prev_pn = -1;
        for (int j = 0; j < nnf; j++) {
            int pn = (j < 4 * T - 1 ? j : 4 * T - 1) >> 2;
            if (pn != prev_pn) {
                plan_n.minphase_resp(spec_n + (size_t)pn * N_BINS_N, hr, hi);
                prev_pn = pn;
            }
            const int at = j * 64;
            const float* __restrict px = pad + at;
#ifdef AWA_USE_ASM
            awa_win_mul_asm(xw, px, win_n, N_FFT_N);
            plan_n.rfft(xw, xr, xi);
            awa_cmul_inplace_asm(xr, xi, hr, hi, N_BINS_N);
            xi[0] = 0.0f; xi[h_n] = 0.0f;
            plan_n.irfft(xr, xi, yw);
            awa_ola_add_asm(acc_n + at, yw, win_n_out, N_FFT_N);
#elif defined(__wasm_simd128__)
            wasm_win_mul(xw, px, win_n, N_FFT_N);
            plan_n.rfft(xw, xr, xi);
            wasm_cmul_inplace(xr, xi, hr, hi, N_BINS_N);
            xi[0] = 0.0f; xi[h_n] = 0.0f;
            plan_n.irfft(xr, xi, yw);
            wasm_ola_add(acc_n + at, yw, win_n_out, N_FFT_N);
#else
            for (int i = 0; i < N_FFT_N; i++) xw[i] = px[i] * win_n[i];
            plan_n.rfft(xw, xr, xi);
            for (int k = 0; k < N_BINS_N; k++) {
                float a = xr[k], b = xi[k];
                xr[k] = a * hr[k] - b * hi[k];
                xi[k] = a * hi[k] + b * hr[k];
            }
            xi[0] = 0.0f; xi[h_n] = 0.0f;
            plan_n.irfft(xr, xi, yw);
            float* __restrict pa = acc_n + at;
            for (int i = 0; i < N_FFT_N; i++) pa[i] += yw[i] * win_n_out[i];
#endif
        }
    }

    postprocess_level(acc + h_h, n_samp, end0, end1, pcm_out);
    std::free(work);
}
#else
// ---------------- Tier 1 & Tier 2 Compact MCEP Projection & Zero-FFT Vocoders ----------------
void awa_project_mcep_compact(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                              int T, int D, int ch, int cn,
                              const float* __restrict out_v_T, const float* __restrict out_n_T,
                              const float* __restrict mcep_mean,
                              const float* __restrict prior_h, const float* __restrict prior_n,
                              const float alpha_prior[2], bool has_prior, bool has_coart_prior, bool has_spring_prior,
                              float* __restrict zh_all, float* __restrict zn_all) {
    const float ap0 = alpha_prior[0], ap1 = alpha_prior[1];
    for (int t = 0; t < T; t++) {
        const float* __restrict hdt = hd + t * D;
        int fid = ids[ix[t]];
        float* __restrict zh = zh_all + t * ch;
        float* __restrict zn = zn_all + t * cn;
        int fids[5];
        if (has_coart_prior) {
            for (int o = -2; o <= 2; o++) {
                int s = t + o; if (s < 0) s = 0; else if (s >= T) s = T - 1;
                fids[o + 2] = ids[ix[s]];
            }
        }
        const float* ck = has_spring_prior ? SPRING_K[phoneme_spring_cls(fid)] : COART_K;
        for (int k = 0; k < ch; k++) {
            const float* __restrict wk = out_v_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            float pr = 0.0f;
            if (has_coart_prior) {
                for (int o = 0; o < 5; o++) pr += ck[o] * prior_h[fids[o] * ch + k];
                pr *= ap0;
            } else if (has_prior) pr = ap0 * prior_h[fid * ch + k];
            zh[k] = s + mcep_mean[k] + pr;
        }
        for (int k = 0; k < cn; k++) {
            const float* __restrict wk = out_n_T + k * D;
            float s = 0.0f;
            for (int d = 0; d < D; d++) s += hdt[d] * wk[d];
            float pr = 0.0f;
            if (has_coart_prior) {
                for (int o = 0; o < 5; o++) pr += ck[o] * prior_n[fids[o] * cn + k];
                pr *= ap1;
            } else if (has_prior) pr = ap1 * prior_n[fid * cn + k];
            zn[k] = s + mcep_mean[ch + k] + pr;
        }
    }
}

static inline float eval_mel_dct(const float* __restrict z, int n_coeff, float hz, float inv_mel_max) {
    float th = (fast_logf(1.0f + hz * (1.0f / 700.0f)) * inv_mel_max) * PIF;
    float s1, c1; fast_sincosf(th, s1, c1);
    float c_prev = 1.0f, c_cur = c1;
    float acc = z[0];
    if (n_coeff > 1) acc += z[1] * c_cur;
    for (int k = 2; k < n_coeff; k++) {
        float c_nxt = 2.0f * c1 * c_cur - c_prev;
        acc += z[k] * c_nxt;
        c_prev = c_cur; c_cur = c_nxt;
    }
    return acc < -14.0f ? -14.0f : (acc > 6.0f ? 6.0f : acc);
}

static inline float frame_hz(const float* logf0, int t, int T) {
    float hz = 200.0f * fast_expf(logf0[t < T ? t : T - 1]);
    return hz < 50.0f ? 50.0f : (hz > 1100.0f ? 1100.0f : hz);
}

#if AWA_VOCODER_TIER == 2
// Dynamic acoustic patches: the wavetable is cross-faded between evaluations, so steady frames need none of their own.
// Up to PATCH_MAX frames share one evaluation while their mel-cepstra stay within PATCH_DIST of the previous one.
static constexpr int PATCH_MAX = 3;
static constexpr float PATCH_DIST = 3.0f;

static inline float sq_dist(const float* a, const float* b, int n) {
    float s = 0.0f;
    for (int i = 0; i < n; i++) s += (a[i] - b[i]) * (a[i] - b[i]);
    return s;
}

void awa_vocode_zero_fft(const float* __restrict logf0, const float* __restrict zh_all, const float* __restrict zn_all,
                         int T, int ch, int cn, const float* __restrict phase, int n_phase,
                         int end0, int end1, float* __restrict pcm_out) {
    static constexpr int WT_N = 64, NB = 12;
    const float mel_max = fast_logf(1.0f + 12000.0f / 700.0f);
    const float inv_mel_max = 1.0f / mel_max;
    const int n_samp = T * HOP;
    float* out = (float*)std::malloc((size_t)n_samp * sizeof(float));

    float n_hz[NB];
    for (int b = 0; b < NB; b++) {
        float m = ((float)(b + 1) / (float)(NB + 1)) * mel_max;
        n_hz[b] = 700.0f * (fast_expf(m) - 1.0f);
    }

    float wt_prev[WT_N], wt_cur[WT_N];
    std::memset(wt_prev, 0, sizeof(wt_prev));
    float ph = 0.0f;
    uint32_t lfsr = 0xACE1u;
    float x1_1 = 0, x2_1 = 0, y1_1 = 0, y2_1 = 0;
    float x1_2 = 0, x2_2 = 0, y1_2 = 0, y2_2 = 0;

    auto steady = [&](int t, int ref) {
        return sq_dist(zh_all + t * ch, zh_all + ref * ch, ch) + sq_dist(zn_all + t * cn, zn_all + ref * cn, cn) < PATCH_DIST;
    };
    for (int t0 = 0, t; t0 < T; t0 = t + 1) {
        t = t0; // the patch covers frames t0..t and is evaluated at t
        while (t0 > 0 && t + 1 < T && t + 1 - t0 < PATCH_MAX && steady(t, t0 - 1) && steady(t + 1, t0 - 1)) t++;
        float f_cur = frame_hz(logf0, t, T);

        const float* zh = zh_all + t * ch;
        float h_nyq = 0.46f * (float)SR / f_cur; if (h_nyq < 1.0f) h_nyq = 1.0f;
        int n_harm = (int)h_nyq; if (n_harm > 28) n_harm = 28;
        float norm_h = hot_sqrtf(2.0f / h_nyq);
        std::memset(wt_cur, 0, sizeof(wt_cur));
        for (int m = 1; m <= n_harm; m++) {
            float fh = f_cur * (float)m;
            float amp = fast_expf(eval_mel_dct(zh, ch, fh, inv_mel_max)) * norm_h;
            if (amp < 1e-5f) continue;
            float gp = 0.0f;
            float bin_f = fh * (1.0f / (float)SR);
            for (int i = 0; i < n_phase && i < 8; i++) {
                float val = phase[i] / (1.0f + (float)(i + 1) * 0.25f);
                float sv, cv; fast_sincosf(TWO_PIF * (float)(i + 1) * bin_f, sv, cv);
                gp += 2.0f * val * sv;
            }
            float p_harm = gp + 0.14f * (float)(m * (m - 1));
            float w_step = TWO_PIF * (float)m * (1.0f / (float)WT_N);
            float sw, cw, s0, c0;
            fast_sincosf(w_step, sw, cw);
            fast_sincosf(p_harm, s0, c0);
#ifdef AWA_USE_ASM
            float hp[5] = {amp, c0, s0, cw, sw};
            awa_wt_add_harm_asm(wt_cur, WT_N, hp);
#else
            float cr = c0, sr = s0;
            for (int i = 0; i < WT_N; i++) {
                wt_cur[i] += amp * cr;
                float ncr = cr * cw - sr * sw; sr = cr * sw + sr * cw; cr = ncr;
            }
#endif
        }
        if (t == 0) __builtin_memcpy(wt_prev, wt_cur, sizeof(wt_prev));

        const float* zn = zn_all + t * cn;
        float p1_sum = 1e-12f, f1_sum = 0.0f, p2_sum = 1e-12f, f2_sum = 0.0f;
        for (int b = 0; b < NB; b++) {
            float pw = fast_expf(2.0f * eval_mel_dct(zn, cn, n_hz[b], inv_mel_max));
            if (n_hz[b] < 3800.0f) { p1_sum += pw; f1_sum += pw * n_hz[b]; }
            else                   { p2_sum += pw; f2_sum += pw * n_hz[b]; }
        }
        float fc1 = f1_sum / p1_sum; if (fc1 < 700.0f) fc1 = 700.0f; else if (fc1 > 3600.0f) fc1 = 3600.0f;
        float fc2 = f2_sum / p2_sum; if (fc2 < 4000.0f) fc2 = 4000.0f; else if (fc2 > 10000.0f) fc2 = 10000.0f;
        float g1 = hot_sqrtf(p1_sum * (1.0f / 6.0f)) * 1.45f;
        float g2 = hot_sqrtf(p2_sum * (1.0f / 6.0f)) * 1.45f;

        auto mk_bp = [&](float fc, float Q, float& b0, float& a1, float& a2) {
            float sw, cw; fast_sincosf(TWO_PIF * fc * (1.0f / (float)SR), sw, cw);
            float al = sw / (2.0f * Q), inv = 1.0f / (1.0f + al);
            b0 = al * inv; a1 = (-2.0f * cw) * inv; a2 = (1.0f - al) * inv;
        };
        float b0_1, a1_1, a2_1, b0_2, a1_2, a2_2;
        mk_bp(fc1, 1.25f, b0_1, a1_1, a2_1);
        mk_bp(fc2, 1.15f, b0_2, a1_2, a2_2);

        const int n_patch = (t + 1 - t0) * HOP;
        const float inv_patch = 1.0f / (float)n_patch;
        float f = 0.0f, df = 0.0f;
        float* __restrict ot = out + t0 * HOP;
        for (int j = 0; j < n_patch; j++) {
            if (j % HOP == 0) {
                f = frame_hz(logf0, t0 + j / HOP, T);
                df = (frame_hz(logf0, t0 + j / HOP + 1, T) - f) * (1.0f / (float)HOP);
            }
            ph += f * (1.0f / (float)SR);
            if (ph >= 1.0f) ph -= 1.0f;
            float pos = ph * (float)WT_N;
            int i0 = (int)pos & (WT_N - 1), i1 = (i0 + 1) & (WT_N - 1);
            float fr = pos - (float)(int)pos;
            float v_prev = wt_prev[i0] + (wt_prev[i1] - wt_prev[i0]) * fr;
            float v_cur  = wt_cur[i0]  + (wt_cur[i1]  - wt_cur[i0])  * fr;
            float voiced = v_prev + (v_cur - v_prev) * ((float)j * inv_patch);

            uint32_t lsb = lfsr & 1u; lfsr >>= 1; if (lsb) lfsr ^= 0xD0000001u;
            float wn = ((float)(int32_t)lfsr) * (1.73205f / 2147483648.0f);
            float y0_1 = b0_1 * (wn - x2_1) - a1_1 * y1_1 - a2_1 * y2_1;
            x2_1 = x1_1; x1_1 = wn; y2_1 = y1_1; y1_1 = y0_1;
            float y0_2 = b0_2 * (wn - x2_2) - a1_2 * y1_2 - a2_2 * y2_2;
            x2_2 = x1_2; x1_2 = wn; y2_2 = y1_2; y1_2 = y0_2;
            ot[j] = voiced + y0_1 * g1 + y0_2 * g2;
            f += df;
        }
        __builtin_memcpy(wt_prev, wt_cur, sizeof(wt_prev));
    }
    postprocess_level(out, n_samp, end0, end1, pcm_out);
    std::free(out);
}
#else
void awa_vocode_zero_fft(const float* __restrict logf0, const float* __restrict zh_all, const float* __restrict zn_all,
                         int T, int ch, int cn, const float* __restrict phase, int n_phase,
                         int end0, int end1, float* __restrict pcm_out) {
    static constexpr int WT_N = 32;
    const float inv_mel_max = 1.0f / fast_logf(1.0f + 12000.0f / 700.0f);
    const int n_samp = T * HOP;
    static const float N_HZ[8] = {1200, 1800, 2600, 3600, 4800, 6400, 8200, 10500};

    float* out = (float*)std::malloc((size_t)(n_samp + 3 * T) * sizeof(float));
    float* frame_v_amp = out + n_samp;
    float* frame_n_amp = frame_v_amp + T;
    float* frame_n_clk = frame_n_amp + T;
    uint8_t* wave_ram = (uint8_t*)std::malloc((size_t)(T * WT_N));

    float max_v_amp = 1e-4f, max_n_amp = 1e-4f;
    for (int t = 0; t < T; t++) {
        float f_cur = frame_hz(logf0, t, T);
        const float* zh = zh_all + t * ch;
        float h_nyq = 0.45f * (float)SR / f_cur; if (h_nyq < 1.0f) h_nyq = 1.0f;
        int n_harm = (int)(3600.0f / f_cur); if (n_harm < 2) n_harm = 2; if (n_harm > 12) n_harm = 12;
        float norm_h = hot_sqrtf(2.0f / h_nyq);
        float wt[WT_N]; std::memset(wt, 0, sizeof(wt));
        for (int m = 1; m <= n_harm; m++) {
            float fh = f_cur * (float)m;
            float amp = fast_expf(eval_mel_dct(zh, ch, fh, inv_mel_max)) * norm_h;
            float gp = 0.0f;
            float bin_f = fh * (1.0f / (float)SR);
            for (int i = 0; i < n_phase && i < 6; i++) {
                float val = phase[i] / (1.0f + (float)(i + 1) * 0.25f);
                float sv, cv; fast_sincosf(TWO_PIF * (float)(i + 1) * bin_f, sv, cv);
                gp += 2.0f * val * sv;
            }
            float w_step = TWO_PIF * (float)m * (1.0f / (float)WT_N);
            float sw, cw, s0, c0;
            fast_sincosf(w_step, sw, cw);
            fast_sincosf(gp + 0.16f * (float)(m * (m - 1)), s0, c0);
#ifdef AWA_USE_ASM
            float hp[5] = {amp, c0, s0, cw, sw};
            awa_wt_add_harm_asm(wt, WT_N, hp);
#else
            float cr = c0, sr = s0;
            for (int i = 0; i < WT_N; i++) {
                wt[i] += amp * cr;
                float ncr = cr * cw - sr * sw; sr = cr * sw + sr * cw; cr = ncr;
            }
#endif
        }
        float mean = 0.0f; for (int i = 0; i < WT_N; i++) mean += wt[i]; mean *= (1.0f / (float)WT_N);
        float pk = 1e-6f;
        for (int i = 0; i < WT_N; i++) { wt[i] -= mean; float a = __builtin_fabsf(wt[i]); if (a > pk) pk = a; }
        frame_v_amp[t] = pk; if (pk > max_v_amp) max_v_amp = pk;
        uint8_t* wr = wave_ram + t * WT_N;
        float inv_pk = 7.0f / pk;
        for (int i = 0; i < WT_N; i++) {
            int q = (int)(wt[i] * inv_pk + 8.0f);
            if (q < 0) q = 0; else if (q > 15) q = 15;
            wr[i] = (uint8_t)q;
        }
        const float* zn = zn_all + t * cn;
        float p_tot = 1e-12f, best_p = -1.0f, best_hz = 4800.0f;
        for (int b = 0; b < 8; b++) {
            float pw = fast_expf(2.0f * eval_mel_dct(zn, cn, N_HZ[b], inv_mel_max));
            p_tot += pw; if (pw > best_p) { best_p = pw; best_hz = N_HZ[b]; }
        }
        float na = hot_sqrtf(p_tot * 0.125f) * 0.28f;
        frame_n_amp[t] = na; frame_n_clk[t] = best_hz * 2.0f;
        if (na > max_n_amp) max_n_amp = na;
    }

    float ph = 0.0f, n_acc = 0.0f;
    uint16_t lfsr15 = 0x7FFFu;
    float lfsr_out = 1.0f, prev_lfsr = 1.0f, hp_n = 0.0f;
    float gv_cur = 0.0f, gn_cur = 0.0f, dac_lp = 0.0f;
    auto quant_vol4 = [](float amp, float max_amp) -> float {
        float norm = amp / (max_amp > 1e-6f ? max_amp : 1e-6f);
        if (norm <= 0.0f) return 0.0f;
        int q = (int)(hot_sqrtf(norm > 1.0f ? 1.0f : norm) * 15.0f + 0.5f);
        if (q < 0) q = 0; else if (q > 15) q = 15;
        float r = (float)q * (1.0f / 15.0f);
        return (r * r) * max_amp;
    };

    for (int t = 0; t < T; t++) {
        float f_cur = frame_hz(logf0, t, T);
        float f_nxt = frame_hz(logf0, t + 1, T);
        float df = (f_nxt - f_cur) * (1.0f / (float)HOP), f = f_cur;
        float gv_tgt = quant_vol4(frame_v_amp[t], max_v_amp);
        float gn_tgt = quant_vol4(frame_n_amp[t], max_n_amp);
        float n_step = frame_n_clk[t] * (1.0f / (float)SR);
        const uint8_t* wr = wave_ram + t * WT_N;
        const uint8_t* wr_prev = (t > 0) ? (wave_ram + (t - 1) * WT_N) : wr;
        float* __restrict ot = out + t * HOP;

        for (int j = 0; j < HOP; j++) {
            gv_cur += 0.04f * (gv_tgt - gv_cur);
            gn_cur += 0.04f * (gn_tgt - gn_cur);
            ph += f * (1.0f / (float)SR);
            if (ph >= 1.0f) ph -= 1.0f;
            int idx = ((int)(ph * (float)WT_N)) & (WT_N - 1);
            float w_now = ((float)wr[idx] - 7.5f) * (1.0f / 7.5f);
            if (j < 16) {
                float w_old = ((float)wr_prev[idx] - 7.5f) * (1.0f / 7.5f);
                w_now = w_old + (w_now - w_old) * ((float)j * (1.0f / 16.0f));
            }
            n_acc += n_step;
            while (n_acc >= 1.0f) {
                n_acc -= 1.0f;
                uint16_t x = (uint16_t)((lfsr15 ^ (lfsr15 >> 1)) & 1u);
                lfsr15 = (uint16_t)((lfsr15 >> 1) | (x << 14));
                lfsr_out = (lfsr15 & 1u) ? -1.0f : 1.0f;
            }
            hp_n = (lfsr_out - prev_lfsr) * 0.5f + 0.72f * hp_n;
            prev_lfsr = lfsr_out;
            dac_lp += 0.58f * ((w_now * gv_cur + hp_n * gn_cur) - dac_lp);
            ot[j] = dac_lp;
            f += df;
        }
    }
    postprocess_level(out, n_samp, end0, end1, pcm_out);
    std::free(wave_ram);
    std::free(out);
}
#endif
#endif
