// Hot SIMD/ASM-optimized compute kernels for awa-tts (compiled with -O2 while cold code uses -Oz!)
#pragma once
#include <stdint.h>

// Portable ABI-safe argument block for register-resident D=12 (252B A26) assembly kernels.
// Pointers first (naturally aligned on both 32-bit and 64-bit), followed by 6x int32_t (zero padding).
struct AwaD12Args {
    float* h;
    float* r_buf;
    const float* gb;
    const float* dw_T;
    const float* w1_T;
    const float* w2;
    int32_t T;
    int32_t H_act;
    int32_t ksz;
    int32_t loop_off;
    int32_t loops;
    int32_t n_loops;
};

void awa_rms_norm(float* __restrict x, int T, int D);

void awa_run_stack(float* __restrict h, float* __restrict r_buf,
                   int T, int D, int H_act, int ksz,
                   int loop_off, int loops, int n_loops,
                   const float* __restrict gb,
                   const float* __restrict dw_T,
                   const float* __restrict w1_T,
                   const float* __restrict w2);

#if AWA_VOCODER_TIER == 3
void awa_project_spec_coart(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                            int T, int D, int ch, int cn,
                            const float* __restrict out_v_T, const float* __restrict out_n_T,
                            const float* __restrict mcep_mean,
                            const float* __restrict prior_sh64, const float* __restrict prior_sn32,
                            const float alpha_prior[2], bool has_spring_prior,
                            const float* __restrict Bh64, const float* __restrict Bn32,
                            const int* __restrict hi0, const float* __restrict hfr,
                            const int* __restrict ni0, const float* __restrict nfr,
                            float* __restrict spec_h, float* __restrict spec_n);

void awa_project_spec_mcep(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                           int T, int D, int ch, int cn,
                           const float* __restrict out_v_T, const float* __restrict out_n_T,
                           const float* __restrict mcep_mean,
                           const float* __restrict prior_h, const float* __restrict prior_n,
                           const float alpha_prior[2], bool has_prior,
                           const float* __restrict Bh, const float* __restrict Bn,
                           float* __restrict spec_h, float* __restrict spec_n);

void awa_vocode_tier3(const float* __restrict logf0, const float* __restrict spec_h, const float* __restrict spec_n,
                      int T, const float* __restrict phase, int n_phase, int end0, int end1,
                      float* __restrict pcm_out);
#else
void awa_project_mcep_compact(const float* __restrict hd, const int* __restrict ids, const int* __restrict ix,
                              int T, int D, int ch, int cn,
                              const float* __restrict out_v_T, const float* __restrict out_n_T,
                              const float* __restrict mcep_mean,
                              const float* __restrict prior_h, const float* __restrict prior_n,
                              const float alpha_prior[2], bool has_prior, bool has_coart_prior, bool has_spring_prior,
                              float* __restrict zh_all, float* __restrict zn_all);

void awa_vocode_zero_fft(const float* __restrict logf0, const float* __restrict zh_all, const float* __restrict zn_all,
                         int T, int ch, int cn, const float* __restrict phase, int n_phase,
                         int end0, int end1, float* __restrict pcm_out);
#endif
