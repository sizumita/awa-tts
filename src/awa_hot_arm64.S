// Hand-crafted ARM64 NEON Assembly Hot Kernels for awa-tts (Apple Silicon / RPi 4/5 / Jetson / AArch64)
// Total footprint: < 1.2 KB of razor-tight NEON machine code (Mach-O & Linux ELF portable)
//   - awa_win_mul_asm       : 4-wide NEON window multiply
//   - awa_ola_add_asm       : 4-wide NEON overlap-add FMA
//   - awa_cmul_inplace_asm  : 4-wide NEON in-place complex spectrum multiply
//   - awa_wt_add_harm_asm   : Tier 2/1 harmonic quadrature oscillator accumulate
//   - awa_polar_4x_asm      : 4-wide NEON vectorized expf + sincosf
//   - awa_rms_norm_asm      : 4-wide NEON RMSNorm
//   - awa_cfft_stage_asm    : 4-wide NEON complex FFT butterfly (len >= 8)
//   - awa_run_stack_d12_asm : Register-resident D=12 (252B A26) DWConv + Fused ReLU FFN
#if defined(__APPLE__)
#define SYM(name) _##name
#else
#define SYM(name) name
#endif

.text
.align 4

// =============================================================================
// void awa_win_mul_asm(float* dst, const float* a, const float* b, int n)  (n % 4 == 0)
// =============================================================================
.globl SYM(awa_win_mul_asm)
SYM(awa_win_mul_asm):
    cbz     w3, .Lwm_done
.Lwm_loop:
    ldr     q0, [x1], #16
    ldr     q1, [x2], #16
    fmul    v0.4s, v0.4s, v1.4s
    str     q0, [x0], #16
    subs    w3, w3, #4
    b.gt    .Lwm_loop
.Lwm_done:
    ret

// =============================================================================
// void awa_ola_add_asm(float* dst, const float* a, const float* b, int n)  (n % 4 == 0)
// =============================================================================
.globl SYM(awa_ola_add_asm)
SYM(awa_ola_add_asm):
    cbz     w3, .Loa_done
.Loa_loop:
    ldr     q0, [x0]
    ldr     q1, [x1], #16
    ldr     q2, [x2], #16
    fmla    v0.4s, v1.4s, v2.4s
    str     q0, [x0], #16
    subs    w3, w3, #4
    b.gt    .Loa_loop
.Loa_done:
    ret

// =============================================================================
// void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n)
//   x0=xr, x1=xi, x2=hr, x3=hi, w4=n
// =============================================================================
.globl SYM(awa_cmul_inplace_asm)
SYM(awa_cmul_inplace_asm):
    lsr     w5, w4, #2
    cbz     w5, .Lcm_tail
.Lcm_loop:
    ldr     q0, [x0]
    ldr     q1, [x1]
    ldr     q2, [x2], #16
    ldr     q3, [x3], #16
    fmul    v4.4s, v0.4s, v2.4s
    fmls    v4.4s, v1.4s, v3.4s
    fmul    v5.4s, v0.4s, v3.4s
    fmla    v5.4s, v1.4s, v2.4s
    str     q4, [x0], #16
    str     q5, [x1], #16
    subs    w5, w5, #1
    b.ne    .Lcm_loop
.Lcm_tail:
    and     w4, w4, #3
    cbz     w4, .Lcm_done
.Lcm_tloop:
    ldr     s0, [x0]
    ldr     s1, [x1]
    ldr     s2, [x2], #4
    ldr     s3, [x3], #4
    fmul    s4, s0, s2
    fmsub   s4, s1, s3, s4
    fmul    s5, s0, s3
    fmadd   s5, s1, s2, s5
    str     s4, [x0], #4
    str     s5, [x1], #4
    subs    w4, w4, #1
    b.ne    .Lcm_tloop
.Lcm_done:
    ret

// =============================================================================
// void awa_wt_add_harm_asm(float* wt, int n, const float* params)
//   params = {amp, c0, s0, cw, sw}
// =============================================================================
.globl SYM(awa_wt_add_harm_asm)
SYM(awa_wt_add_harm_asm):
    cbz     w1, .Lwt_done
    ldr     s0, [x2, #0]        // amp
    ldr     s1, [x2, #4]        // cr
    ldr     s2, [x2, #8]        // sr
    ldr     s3, [x2, #12]       // cw
    ldr     s4, [x2, #16]       // sw
.Lwt_loop:
    ldr     s5, [x0]
    fmadd   s5, s0, s1, s5
    str     s5, [x0], #4
    fmul    s6, s1, s3
    fmsub   s6, s2, s4, s6      // ncr = cr*cw - sr*sw
    fmul    s7, s1, s4
    fmadd   s2, s2, s3, s7      // sr  = cr*sw + sr*cw
    fmov    s1, s6
    subs    w1, w1, #1
    b.ne    .Lwt_loop
.Lwt_done:
    ret

// =============================================================================
// void awa_polar_4x_asm(const float* lm, const float* ph, float* hr, float* hi, int n4)
//   4-wide NEON vectorized expf(lm) * (cos(ph), sin(ph)) for n4*4 bins
// =============================================================================
#if defined(__APPLE__)
.section __TEXT,__const
#else
.section .rodata
#endif
.align 4
.Lpc:
    .float  1.44269504, 0.69314718, 0.5, 0.16666667        // 0:  inv_ln2, ln2, 0.5, 1/6
    .float  0.04166667, 0.00833333, 1.0, -80.0             // 16: 1/24, 1/120, 1.0, -80
    .float  0.63661977, 1.57079637, 4.371139e-8, 80.0      // 32: 2/pi, pi/2_hi, pi/2_lo, +80
    .float -0.16666667, 0.00833333, -0.0001984127, -0.5    // 48: s3, s5, s7, c2
    .float  0.04166667, -0.0013888889, 0.0, 0.0            // 64: c4, c6

.text
.align 4
.globl SYM(awa_polar_4x_asm)
SYM(awa_polar_4x_asm):
    cbz     w4, .Lpl_done
#if defined(__APPLE__)
    adrp    x9, .Lpc@PAGE
    add     x9, x9, .Lpc@PAGEOFF
#else
    adrp    x9, .Lpc
    add     x9, x9, :lo12:.Lpc
#endif
    ldr     q20, [x9, #0]
    ldr     q21, [x9, #16]
    ldr     q22, [x9, #32]
    ldr     q23, [x9, #48]
    ldr     q24, [x9, #64]
    dup     v25.4s, v20.s[2]    // 0.5
    dup     v26.4s, v21.s[2]    // 1.0
    dup     v27.4s, v21.s[3]    // -80.0
    dup     v28.4s, v22.s[3]    // +80.0
    movi    v29.4s, #127
    movi    v30.4s, #1
    movi    v31.4s, #2
.Lpl_loop:
    ldr     q0, [x0], #16
    fmax    v0.4s, v0.4s, v27.4s
    fmin    v0.4s, v0.4s, v28.4s
    mov     v1.16b, v25.16b
    fmla    v1.4s, v0.4s, v20.s[0]
    frintm  v1.4s, v1.4s
    fcvtzs  v2.4s, v1.4s
    fmls    v0.4s, v1.4s, v20.s[1]
    dup     v3.4s, v21.s[0]
    fmla    v3.4s, v0.4s, v21.s[1]
    dup     v4.4s, v20.s[3]
    fmla    v4.4s, v0.4s, v3.4s
    mov     v3.16b, v25.16b
    fmla    v3.4s, v0.4s, v4.4s
    mov     v4.16b, v26.16b
    fmla    v4.4s, v0.4s, v3.4s
    mov     v3.16b, v26.16b
    fmla    v3.4s, v0.4s, v4.4s
    add     v2.4s, v2.4s, v29.4s
    shl     v2.4s, v2.4s, #23
    fmul    v16.4s, v3.4s, v2.4s

    ldr     q0, [x1], #16
    mov     v1.16b, v25.16b
    fmla    v1.4s, v0.4s, v22.s[0]
    frintm  v1.4s, v1.4s
    fcvtzs  v2.4s, v1.4s
    fmls    v0.4s, v1.4s, v22.s[1]
    fmla    v0.4s, v1.4s, v22.s[2]
    fmul    v3.4s, v0.4s, v0.4s

    dup     v4.4s, v23.s[1]
    fmla    v4.4s, v3.4s, v23.s[2]
    dup     v5.4s, v23.s[0]
    fmla    v5.4s, v3.4s, v4.4s
    mov     v4.16b, v26.16b
    fmla    v4.4s, v3.4s, v5.4s
    fmul    v4.4s, v0.4s, v4.4s

    dup     v5.4s, v24.s[0]
    fmla    v5.4s, v3.4s, v24.s[1]
    dup     v6.4s, v23.s[3]
    fmla    v6.4s, v3.4s, v5.4s
    mov     v5.16b, v26.16b
    fmla    v5.4s, v3.4s, v6.4s

    cmtst   v6.4s, v2.4s, v30.4s
    mov     v7.16b, v6.16b
    bsl     v7.16b, v5.16b, v4.16b
    bsl     v6.16b, v4.16b, v5.16b

    and     v1.16b, v2.16b, v31.16b
    shl     v1.4s, v1.4s, #30
    eor     v7.16b, v7.16b, v1.16b

    add     v2.4s, v2.4s, v30.4s
    and     v1.16b, v2.16b, v31.16b
    shl     v1.4s, v1.4s, #30
    eor     v6.16b, v6.16b, v1.16b

    fmul    v6.4s, v16.4s, v6.4s
    fmul    v7.4s, v16.4s, v7.4s
    str     q6, [x2], #16
    str     q7, [x3], #16
    subs    w4, w4, #1
    b.ne    .Lpl_loop
.Lpl_done:
    ret

// =============================================================================
// void awa_rms_norm_asm(float* x, int T, int D)
// =============================================================================
.globl SYM(awa_rms_norm_asm)
SYM(awa_rms_norm_asm):
    cbz     w1, .Lrn_done
    scvtf   s6, w2
    fmov    s7, #1.0
    fdiv    s6, s7, s6
    movz    w9, #0x1c00
    movk    w9, #0x3401, lsl #16
    fmov    s5, w9
.Lrn_t:
    mov     x3, x0
    mov     w4, w2
    movi    v0.4s, #0
.Lrn_sum4:
    cmp     w4, #4
    b.lt    .Lrn_sum1
    ldr     q1, [x3], #16
    fmla    v0.4s, v1.4s, v1.4s
    sub     w4, w4, #4
    b       .Lrn_sum4
.Lrn_sum1:
    faddp   v0.4s, v0.4s, v0.4s
    faddp   s0, v0.2s
    cbz     w4, .Lrn_inv
.Lrn_sum_tail:
    ldr     s1, [x3], #4
    fmadd   s0, s1, s1, s0
    subs    w4, w4, #1
    b.ne    .Lrn_sum_tail
.Lrn_inv:
    fmadd   s0, s0, s6, s5
    fsqrt   s0, s0
    fdiv    s0, s7, s0
    dup     v2.4s, v0.s[0]
    mov     x3, x0
    mov     w4, w2
.Lrn_mul4:
    cmp     w4, #4
    b.lt    .Lrn_mul1
    ldr     q1, [x3]
    fmul    v1.4s, v1.4s, v2.4s
    str     q1, [x3], #16
    sub     w4, w4, #4
    b       .Lrn_mul4
.Lrn_mul1:
    cbz     w4, .Lrn_next
.Lrn_mul_tail:
    ldr     s1, [x3]
    fmul    s1, s1, s0
    str     s1, [x3], #4
    subs    w4, w4, #1
    b.ne    .Lrn_mul_tail
.Lrn_next:
    add     x0, x0, x2, lsl #2
    subs    w1, w1, #1
    b.ne    .Lrn_t
.Lrn_done:
    ret

// =============================================================================
// void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s,
//                         int M, int half)
// =============================================================================
.globl SYM(awa_cfft_stage_asm)
SYM(awa_cfft_stage_asm):
    lsl     w6, w5, #1          // len = half << 1
    mov     w7, #0
.Lfft_i:
    cmp     w7, w4
    b.ge    .Lfft_done
    add     x8, x0, x7, lsl #2
    add     x9, x1, x7, lsl #2
    add     x10, x8, x5, lsl #2
    add     x11, x9, x5, lsl #2
    mov     x12, x2
    mov     x13, x3
    mov     w14, w5
.Lfft_j:
    ldr     q0, [x12], #16
    ldr     q1, [x13], #16
    ldr     q2, [x10]
    ldr     q3, [x11]
    fmul    v4.4s, v2.4s, v0.4s
    fmls    v4.4s, v3.4s, v1.4s
    fmul    v5.4s, v2.4s, v1.4s
    fmla    v5.4s, v3.4s, v0.4s
    ldr     q6, [x8]
    ldr     q7, [x9]
    fsub    v2.4s, v6.4s, v4.4s
    fsub    v3.4s, v7.4s, v5.4s
    fadd    v6.4s, v6.4s, v4.4s
    fadd    v7.4s, v7.4s, v5.4s
    str     q2, [x10], #16
    str     q3, [x11], #16
    str     q6, [x8], #16
    str     q7, [x9], #16
    subs    w14, w14, #4
    b.ne    .Lfft_j
    add     w7, w7, w6
    b       .Lfft_i
.Lfft_done:
    ret

// =============================================================================
// void awa_run_stack_d12_asm(const AwaD12Args* args)
//   64-bit offsets: 0=h, 8=r_buf, 16=gb, 24=dw_T, 32=w1_T, 40=w2,
//                   48=T, 52=H_act, 56=ksz, 60=loop_off, 64=loops, 68=n_loops
// =============================================================================
.globl SYM(awa_run_stack_d12_asm)
SYM(awa_run_stack_d12_asm):
    stp     x19, x20, [sp, #-96]!
    stp     x21, x22, [sp, #16]
    stp     x23, x24, [sp, #32]
    stp     x25, x26, [sp, #48]
    stp     x27, x28, [sp, #64]
    stp     x29, x30, [sp, #80]

    ldp     x23, x24, [x0, #0]  // h, r_buf
    ldp     x19, x20, [x0, #16] // gb, dw_T
    ldp     x21, x22, [x0, #32] // w1_T, w2
    ldr     w25, [x0, #48]      // T
    ldr     w26, [x0, #52]      // H_act
    ldr     w27, [x0, #56]      // ksz
    ldr     w5,  [x0, #60]      // loop_off
    ldr     w6,  [x0, #64]      // loops
    ldr     w7,  [x0, #68]      // n_loops
    lsr     w28, w27, #1        // hk = ksz >> 1

    movz    w8, #0xaaab
    movk    w8, #0x3daa, lsl #16 // 1.0f / 12.0f
    fmov    s25, w8
    movz    w8, #0x1c00
    movk    w8, #0x3401, lsl #16 // 1.2e-7f
    fmov    s26, w8
    fmov    s27, #1.0
    dup     v28.4s, v27.s[0]

    mov     w9, #0
.Ld12_loop:
    cmp     w9, w6
    b.ge    .Ld12_done

    mov     w10, #3
    udiv    w11, w9, w10
    msub    w11, w11, w10, w9
    mov     w10, #1
    lsl     w10, w10, w11       // dil = 1 << (l % 3)

    add     w11, w5, w9
    mov     w12, #48
    mul     w13, w11, w12
    add     x14, x19, x13
    add     w11, w11, w7
    mul     w13, w11, w12
    add     x15, x19, x13

    ldp     q22, q23, [x14]
    ldr     q24, [x14, #32]
    fadd    v22.4s, v22.4s, v28.4s
    fadd    v23.4s, v23.4s, v28.4s
    fadd    v24.4s, v24.4s, v28.4s
    ldp     q29, q30, [x15]
    ldr     q31, [x15, #32]

    mov     x14, x23
    mov     x15, x24
    mov     w11, w25
.Ld12_norm:
    ldp     q0, q1, [x14]
    ldr     q2, [x14, #32]
    fmul    v3.4s, v0.4s, v0.4s
    fmla    v3.4s, v1.4s, v1.4s
    fmla    v3.4s, v2.4s, v2.4s
    faddp   v3.4s, v3.4s, v3.4s
    faddp   s3, v3.2s
    fmadd   s3, s3, s25, s26
    fsqrt   s3, s3
    fdiv    s3, s27, s3
    dup     v3.4s, v3.s[0]
    fmul    v0.4s, v0.4s, v3.4s
    fmul    v1.4s, v1.4s, v3.4s
    fmul    v2.4s, v2.4s, v3.4s
    mov     v4.16b, v29.16b
    mov     v5.16b, v30.16b
    mov     v6.16b, v31.16b
    fmla    v4.4s, v0.4s, v22.4s
    fmla    v5.4s, v1.4s, v23.4s
    fmla    v6.4s, v2.4s, v24.4s
    stp     q4, q5, [x15]
    str     q6, [x15, #32]
    add     x14, x14, #48
    add     x15, x15, #48
    subs    w11, w11, #1
    b.ne    .Ld12_norm

    mov     x14, x23
    mov     w11, #0
.Ld12_t:
    cmp     w11, w25
    b.ge    .Ld12_next_l

    movi    v16.4s, #0
    movi    v17.4s, #0
    movi    v18.4s, #0

    mov     w12, #0
    mov     x15, x20
.Ld12_dw:
    sub     w13, w12, w28
    madd    w13, w13, w10, w11
    cmp     w13, w25
    b.hs    .Ld12_dw_skip
    mov     w16, #48
    umull   x16, w13, w16
    add     x16, x24, x16
    ldp     q0, q1, [x16]
    ldr     q2, [x16, #32]
    ldp     q3, q4, [x15]
    ldr     q5, [x15, #32]
    fmla    v16.4s, v0.4s, v3.4s
    fmla    v17.4s, v1.4s, v4.4s
    fmla    v18.4s, v2.4s, v5.4s
.Ld12_dw_skip:
    add     x15, x15, #48
    add     w12, w12, #1
    cmp     w12, w27
    b.lt    .Ld12_dw

    ldp     q19, q20, [x14]
    ldr     q21, [x14, #32]

    mov     w12, w26
    cbz     w12, .Ld12_ffn_done
    mov     x15, x21
    mov     x16, x22
.Ld12_ffn:
    ldp     q0, q1, [x15]
    ldr     q2, [x15, #32]
    fmul    v3.4s, v16.4s, v0.4s
    fmla    v3.4s, v17.4s, v1.4s
    fmla    v3.4s, v18.4s, v2.4s
    faddp   v3.4s, v3.4s, v3.4s
    faddp   s3, v3.2s
    fcmp    s3, #0.0
    b.le    .Ld12_ffn_skip
    ldp     q4, q5, [x16]
    ldr     q6, [x16, #32]
    fmla    v19.4s, v4.4s, v3.s[0]
    fmla    v20.4s, v5.4s, v3.s[0]
    fmla    v21.4s, v6.4s, v3.s[0]
.Ld12_ffn_skip:
    add     x15, x15, #48
    add     x16, x16, #48
    subs    w12, w12, #1
    b.ne    .Ld12_ffn
.Ld12_ffn_done:
    stp     q19, q20, [x14]
    str     q21, [x14, #32]
    add     x14, x14, #48
    add     w11, w11, #1
    b       .Ld12_t

.Ld12_next_l:
    add     w9, w9, #1
    b       .Ld12_loop

.Ld12_done:
    mov     x0, x23
    mov     w1, w25
    mov     w2, #12
    bl      SYM(awa_rms_norm_asm)

    ldp     x29, x30, [sp, #80]
    ldp     x27, x28, [sp, #64]
    ldp     x25, x26, [sp, #48]
    ldp     x23, x24, [sp, #32]
    ldp     x21, x22, [sp, #16]
    ldp     x19, x20, [sp], #96
    ret
