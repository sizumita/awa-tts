// Hand-crafted Xtensa LX6 / LX7 (ESP32 & ESP32-S3) Assembly Hot Kernels for awa-tts
// Targets: ESP32 (Xtensa LX6) & ESP32-S3 (Xtensa LX7) under ESP-IDF / PlatformIO / Arduino-ESP32
// Exploits:
//   - Zero-overhead hardware loops (`loopnez`) on inner DSP/NN loops
//   - Hardware single-precision FPU (`madd.s`, `msub.s`, `lsip`/`ssip` post-increment)
//   - Hardware `rsqrt0.s` + 2-step Newton-Raphson fast `1/sqrt(x)` (no slow soft-sqrt/div!)
//   - Register-resident D=12 (252B A26): keeps ct[0..11] in f4..f15 (ZERO stack spill!)
//   - Supports BOTH Windowed ABI (__XTENSA_WINDOWED_ABI__, ESP-IDF default) and Call0 ABI

#if defined(__XTENSA_WINDOWED_ABI__) || !defined(__XTENSA_CALL0_ABI__)
#define AWA_ENTRY(sz)   entry   sp, (sz)
#define AWA_RET(sz)     retw.n
#else
#define AWA_ENTRY(sz)   addi    sp, sp, -(sz)
#define AWA_RET(sz)     addi    sp, sp, (sz); ret.n
#endif

.section .rodata
.align 4
.Lxt_consts:
    .float  0.0                 // +0
    .float  1.0                 // +4
    .float  0.5                 // +8
    .float  1.5                 // +12
    .float  0.0833333358        // +16 (1/12)
    .float  1.2e-7              // +20 (eps)

.text
.align 4

// =============================================================================
// void awa_win_mul_asm(float* dst, const float* a, const float* b, int n)
//   a2=dst, a3=a, a4=b, a5=n
// =============================================================================
.globl awa_win_mul_asm
.type  awa_win_mul_asm, @function
awa_win_mul_asm:
    AWA_ENTRY(16)
    loopnez a5, .Lwm_end
    lsip    f0, a3, 4
    lsip    f1, a4, 4
    mul.s   f0, f0, f1
    ssip    f0, a2, 4
.Lwm_end:
    AWA_RET(16)

// =============================================================================
// void awa_ola_add_asm(float* dst, const float* a, const float* b, int n)
//   a2=dst, a3=a, a4=b, a5=n
// =============================================================================
.globl awa_ola_add_asm
.type  awa_ola_add_asm, @function
awa_ola_add_asm:
    AWA_ENTRY(16)
    loopnez a5, .Loa_end
    lsi     f0, a2, 0
    lsip    f1, a3, 4
    lsip    f2, a4, 4
    madd.s  f0, f1, f2
    ssip    f0, a2, 4
.Loa_end:
    AWA_RET(16)

// =============================================================================
// void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n)
//   a2=xr, a3=xi, a4=hr, a5=hi, a6=n
// =============================================================================
.globl awa_cmul_inplace_asm
.type  awa_cmul_inplace_asm, @function
awa_cmul_inplace_asm:
    AWA_ENTRY(16)
    loopnez a6, .Lcm_end
    lsi     f0, a2, 0           // xr
    lsi     f1, a3, 0           // xi
    lsip    f2, a4, 4           // hr
    lsip    f3, a5, 4           // hi
    mul.s   f4, f0, f2
    msub.s  f4, f1, f3          // xr*hr - xi*hi
    mul.s   f5, f0, f3
    madd.s  f5, f1, f2          // xr*hi + xi*hr
    ssip    f4, a2, 4
    ssip    f5, a3, 4
.Lcm_end:
    AWA_RET(16)

// =============================================================================
// void awa_wt_add_harm_asm(float* wt, int n, const float* params)
//   Tier 2 Zero-FFT MCU & Tier 1 APU harmonic wavetable oscillator (ZERO branch overhead!)
//   a2=wt, a3=n, a4=params ({amp, c0, s0, cw, sw})
// =============================================================================
.globl awa_wt_add_harm_asm
.type  awa_wt_add_harm_asm, @function
awa_wt_add_harm_asm:
    AWA_ENTRY(16)
    lsi     f0, a4, 0           // amp
    lsi     f1, a4, 4           // cr
    lsi     f2, a4, 8           // sr
    lsi     f3, a4, 12          // cw
    lsi     f4, a4, 16          // sw
    loopnez a3, .Lwt_end
    lsi     f5, a2, 0
    madd.s  f5, f0, f1          // wt[i] += amp * cr
    ssip    f5, a2, 4
    mul.s   f6, f1, f3
    msub.s  f6, f2, f4          // ncr = cr*cw - sr*sw
    mul.s   f7, f1, f4
    madd.s  f7, f2, f3          // nsr = cr*sw + sr*cw
    mov.s   f1, f6
    mov.s   f2, f7
.Lwt_end:
    AWA_RET(16)

// =============================================================================
// void awa_rms_norm_asm(float* x, int T, int D)
//   a2=x, a3=T, a4=D
// =============================================================================
.literal_position
.globl awa_rms_norm_asm
.type  awa_rms_norm_asm, @function
awa_rms_norm_asm:
    AWA_ENTRY(16)
    beqz    a3, .Lrn_done
    movi    a5, .Lxt_consts
    lsi     f8, a5, 0           // 0.0
    lsi     f9, a5, 4           // 1.0
    lsi     f10, a5, 8          // 0.5
    lsi     f11, a5, 12         // 1.5
    lsi     f12, a5, 20         // 1.2e-7
    // invD = 1.0f / (float)D via recip0.s + 2 Newton steps
    float.s f6, a4, 0
    recip0.s f7, f6
    mov.s   f1, f9
    msub.s  f1, f6, f7
    madd.s  f7, f7, f1
    mov.s   f1, f9
    msub.s  f1, f6, f7
    madd.s  f7, f7, f1          // f7 = invD
    slli    a7, a4, 2           // D * 4
.Lrn_t:
    mov     a6, a2
    mov.s   f0, f8              // sum = 0
    loopnez a4, .Lrn_sum_end
    lsip    f1, a6, 4
    madd.s  f0, f1, f1
.Lrn_sum_end:
    mov.s   f2, f12             // eps
    madd.s  f2, f0, f7          // x = sum * invD + eps
    // inv = 1 / sqrt(x) via rsqrt0.s + 2 Newton-Raphson steps
    mul.s   f3, f2, f10         // 0.5 * x
    rsqrt0.s f4, f2             // y0
    mul.s   f5, f4, f4
    mov.s   f1, f11
    msub.s  f1, f3, f5
    mul.s   f4, f4, f1          // y1
    mul.s   f5, f4, f4
    mov.s   f1, f11
    msub.s  f1, f3, f5
    mul.s   f4, f4, f1          // y2 = inv
    mov     a6, a2
    loopnez a4, .Lrn_mul_end
    lsi     f1, a6, 0
    mul.s   f1, f1, f4
    ssip    f1, a6, 4
.Lrn_mul_end:
    add     a2, a2, a7
    addi    a3, a3, -1
    bnez    a3, .Lrn_t
.Lrn_done:
    AWA_RET(16)

// =============================================================================
// void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s,
//                         int M, int half)
//   a2=re, a3=im, a4=wr_s, a5=wi_s, a6=M, a7=half
// =============================================================================
.globl awa_cfft_stage_asm
.type  awa_cfft_stage_asm, @function
awa_cfft_stage_asm:
    AWA_ENTRY(32)
    slli    a8, a7, 1           // len = half << 1
    slli    a9, a7, 2           // half * 4
    movi    a10, 0              // i = 0
.Lfft_i:
    bge     a10, a6, .Lfft_done
    slli    a11, a10, 2
    add     a12, a2, a11        // ru
    add     a13, a3, a11        // iu
    add     a14, a12, a9        // rv
    add     a15, a13, a9        // iv
    s32i    a4, sp, 0
    s32i    a5, sp, 4
    loopnez a7, .Lfft_j_end
    lsip    f0, a4, 4           // wr
    lsip    f1, a5, 4           // wi
    lsi     f2, a14, 0          // vr
    lsi     f3, a15, 0          // vi
    mul.s   f4, f2, f0
    msub.s  f4, f3, f1          // tr
    mul.s   f5, f2, f1
    madd.s  f5, f3, f0          // ti
    lsi     f6, a12, 0          // ur
    lsi     f7, a13, 0          // ui
    sub.s   f2, f6, f4
    sub.s   f3, f7, f5
    add.s   f6, f6, f4
    add.s   f7, f7, f5
    ssip    f2, a14, 4
    ssip    f3, a15, 4
    ssip    f6, a12, 4
    ssip    f7, a13, 4
.Lfft_j_end:
    l32i    a4, sp, 0
    l32i    a5, sp, 4
    add     a10, a10, a8
    j       .Lfft_i
.Lfft_done:
    AWA_RET(32)

// =============================================================================
// void awa_run_stack_d12_asm(const AwaD12Args* args)
//   Register-resident D=12 (252B A26) for ESP32 / ESP32-S3:
//   Keeps ct[0..11] in f4..f15 across DWConv & FFN (ZERO stack spill!)
//   32-bit offsets: 0=h, 4=r_buf, 8=gb, 12=dw_T, 16=w1_T, 20=w2,
//                   24=T, 28=H_act, 32=ksz, 36=loop_off, 40=loops, 44=n_loops
// =============================================================================
.globl awa_run_stack_d12_asm
.type  awa_run_stack_d12_asm, @function
awa_run_stack_d12_asm:
    AWA_ENTRY(96)
    // Local stack frame: [0..47]=g1[12], [48]=l, [52]=dil, [56]=l_mod3, [60]=args
    s32i    a2, sp, 60
    movi    a3, 0
    s32i    a3, sp, 48          // l = 0
    s32i    a3, sp, 56          // l % 3 = 0

.Ld12_loop:
    l32i    a2, sp, 60          // args
    l32i    a3, sp, 48          // l
    l32i    a4, a2, 40          // loops
    bge     a3, a4, .Ld12_done

    // dil = 1 << l_mod3
    l32i    a4, sp, 56
    movi    a5, 1
    ssl     a4
    sll     a5, a5              // a5 = dil
    s32i    a5, sp, 52

    // g_ptr = gb + (loop_off + l)*48, b_ptr = gb + (n_loops + loop_off + l)*48
    l32i    a6, a2, 36          // loop_off
    add     a6, a6, a3
    movi    a7, 48
    mull    a8, a6, a7
    l32i    a9, a2, 8           // gb
    add     a10, a9, a8         // g_ptr
    l32i    a8, a2, 44          // n_loops
    add     a6, a6, a8
    mull    a8, a6, a7
    add     a11, a9, a8         // b_ptr

    // Precompute g1[0..11] = 1 + g[0..11] into [sp..sp+44]
    movi    a12, .Lxt_consts
    lsi     f0, a12, 4          // 1.0
    mov     a13, sp
    movi    a14, 12
    loopnez a14, .Ld12_g1_end
    lsip    f1, a10, 4
    add.s   f1, f1, f0
    ssip    f1, a13, 4
.Ld12_g1_end:

    // Pass 1: RMSNorm + FiLM over t = 0..T-1
    l32i    a6, a2, 0           // ht = h
    l32i    a7, a2, 4           // rt = r_buf
    l32i    a8, a2, 24          // cnt = T
    lsi     f12, a12, 16        // 1/12
    lsi     f13, a12, 20        // eps
    lsi     f14, a12, 8         // 0.5
    lsi     f15, a12, 12        // 1.5
.Ld12_norm:
    mov     a9, a6
    lsi     f0, a12, 0          // sum = 0
    movi    a10, 12
    loopnez a10, .Ld12_nsum_end
    lsip    f1, a9, 4
    madd.s  f0, f1, f1
.Ld12_nsum_end:
    mov.s   f2, f13             // eps
    madd.s  f2, f0, f12         // x = sum/12 + eps
    mul.s   f3, f2, f14         // 0.5 * x
    rsqrt0.s f4, f2
    mul.s   f5, f4, f4
    mov.s   f1, f15
    msub.s  f1, f3, f5
    mul.s   f4, f4, f1
    mul.s   f5, f4, f4
    mov.s   f1, f15
    msub.s  f1, f3, f5
    mul.s   f4, f4, f1          // f4 = inv

    mov     a9, a6              // ht
    mov     a10, sp             // g1
    mov     a13, a11            // b_ptr
    movi    a14, 12
    loopnez a14, .Ld12_nfilm_end
    lsip    f0, a9, 4           // ht[d]
    lsip    f1, a10, 4          // g1[d]
    lsip    f2, a13, 4          // b[d]
    mul.s   f1, f1, f4          // g1[d] * inv
    madd.s  f2, f0, f1          // b[d] + ht[d] * g1[d] * inv
    ssip    f2, a7, 4           // rt[d]
.Ld12_nfilm_end:
    addi    a6, a6, 48
    addi    a8, a8, -1
    bnez    a8, .Ld12_norm

    // Pass 2: Register-resident DWConv + Fused ReLU-skip FFN (ct[0..11] in f4..f15!)
    l32i    a2, sp, 60          // args
    l32i    a6, a2, 0           // ht = h
    l32i    a7, a2, 24          // T
    movi    a8, 0               // t = 0
    movi    a12, .Lxt_consts
    lsi     f3, a12, 0          // 0.0f
.Ld12_t:
    bge     a8, a7, .Ld12_next_l

    // Zero ct[0..11] in f4..f15
    mov.s   f4,  f3
    mov.s   f5,  f3
    mov.s   f6,  f3
    mov.s   f7,  f3
    mov.s   f8,  f3
    mov.s   f9,  f3
    mov.s   f10, f3
    mov.s   f11, f3
    mov.s   f12, f3
    mov.s   f13, f3
    mov.s   f14, f3
    mov.s   f15, f3

    l32i    a9, a2, 12          // dwj = dw_T
    l32i    a10, a2, 32         // ksz
    srli    a11, a10, 1         // hk
    l32i    a12, sp, 52         // dil
    l32i    a13, a2, 4          // r_buf
    movi    a14, 0              // j = 0
.Ld12_dw:
    sub     a15, a14, a11       // j - hk
    mull    a15, a15, a12       // * dil
    add     a15, a15, a8        // s = t + (j-hk)*dil
    bgeu    a15, a7, .Ld12_dw_skip
    movi    a5, 48
    mull    a5, a15, a5
    add     a5, a13, a5         // rs = r_buf + s*48
    lsi f0, a5, 0;  lsi f1, a9, 0;  madd.s f4,  f0, f1
    lsi f0, a5, 4;  lsi f1, a9, 4;  madd.s f5,  f0, f1
    lsi f0, a5, 8;  lsi f1, a9, 8;  madd.s f6,  f0, f1
    lsi f0, a5, 12; lsi f1, a9, 12; madd.s f7,  f0, f1
    lsi f0, a5, 16; lsi f1, a9, 16; madd.s f8,  f0, f1
    lsi f0, a5, 20; lsi f1, a9, 20; madd.s f9,  f0, f1
    lsi f0, a5, 24; lsi f1, a9, 24; madd.s f10, f0, f1
    lsi f0, a5, 28; lsi f1, a9, 28; madd.s f11, f0, f1
    lsi f0, a5, 32; lsi f1, a9, 32; madd.s f12, f0, f1
    lsi f0, a5, 36; lsi f1, a9, 36; madd.s f13, f0, f1
    lsi f0, a5, 40; lsi f1, a9, 40; madd.s f14, f0, f1
    lsi f0, a5, 44; lsi f1, a9, 44; madd.s f15, f0, f1
.Ld12_dw_skip:
    addi    a9, a9, 48
    addi    a14, a14, 1
    blt     a14, a10, .Ld12_dw

    // FFN: ct[0..11] still live in f4..f15!
    l32i    a14, a2, 28         // H_act
    beqz    a14, .Ld12_ffn_done
    l32i    a9, a2, 16          // w1j = w1_T
    l32i    a10, a2, 20         // w2j = w2
.Ld12_ffn:
    lsi f1, a9, 0;  mul.s  f0, f4,  f1
    lsi f1, a9, 4;  madd.s f0, f5,  f1
    lsi f1, a9, 8;  madd.s f0, f6,  f1
    lsi f1, a9, 12; madd.s f0, f7,  f1
    lsi f1, a9, 16; madd.s f0, f8,  f1
    lsi f1, a9, 20; madd.s f0, f9,  f1
    lsi f1, a9, 24; madd.s f0, f10, f1
    lsi f1, a9, 28; madd.s f0, f11, f1
    lsi f1, a9, 32; madd.s f0, f12, f1
    lsi f1, a9, 36; madd.s f0, f13, f1
    lsi f1, a9, 40; madd.s f0, f14, f1
    lsi f1, a9, 44; madd.s f0, f15, f1
    ule.s   b0, f0, f3          // acc <= 0.0f?
    bt      b0, .Ld12_ffn_skip
    mov     a11, a6             // ht
    mov     a12, a10            // w2j
    movi    a13, 12
    loopnez a13, .Ld12_saxpy_end
    lsi     f1, a11, 0
    lsip    f2, a12, 4
    madd.s  f1, f0, f2
    ssip    f1, a11, 4
.Ld12_saxpy_end:
.Ld12_ffn_skip:
    addi    a9, a9, 48
    addi    a10, a10, 48
    addi    a14, a14, -1
    bnez    a14, .Ld12_ffn
.Ld12_ffn_done:
    addi    a6, a6, 48
    addi    a8, a8, 1
    j       .Ld12_t

.Ld12_next_l:
    l32i    a3, sp, 48
    addi    a3, a3, 1
    s32i    a3, sp, 48
    l32i    a4, sp, 56
    addi    a4, a4, 1
    movi    a5, 3
    bne     a4, a5, .Ld12_m3_ok
    movi    a4, 0
.Ld12_m3_ok:
    s32i    a4, sp, 56
    j       .Ld12_loop

.Ld12_done:
    l32i    a2, sp, 60
#if defined(__XTENSA_WINDOWED_ABI__) || !defined(__XTENSA_CALL0_ABI__)
    l32i    a10, a2, 0          // h
    l32i    a11, a2, 24         // T
    movi    a12, 12
    call8   awa_rms_norm_asm
    retw.n
#else
    s32i    a0, sp, 64
    l32i    a3, a2, 24          // T
    l32i    a2, a2, 0           // h
    movi    a4, 12
    call0   awa_rms_norm_asm
    l32i    a0, sp, 64
    addi    sp, sp, 96
    ret.n
#endif
