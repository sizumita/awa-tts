// Hand-crafted RISC-V RV32IMFC / RV64GC (F-extension) Assembly Hot Kernels for awa-tts
// Target MCUs/SoCs: ESP32-P4 (RV32IMFC), CH32V307, RP2350 (Hazard3), Milk-V, Kendryte K210/K230, SiFive
// Portable across BOTH RV32 (__riscv_xlen==32) AND RV64 (__riscv_xlen==64)!
// Register-resident D=12 (252B A26): keeps all 12 channels ct[0..11] in fs0..fs11 (ZERO stack spill!)
#if __riscv_xlen == 64
#define LPTR       ld
#define SPTR       sd
#define PTRSZ      8
#define OFF_H      0
#define OFF_RBUF   8
#define OFF_GB     16
#define OFF_DW     24
#define OFF_W1     32
#define OFF_W2     40
#define OFF_T      48
#define OFF_HACT   52
#define OFF_KSZ    56
#define OFF_LOFF   60
#define OFF_LOOPS  64
#define OFF_NLOOPS 68
#else
#define LPTR       lw
#define SPTR       sw
#define PTRSZ      4
#define OFF_H      0
#define OFF_RBUF   4
#define OFF_GB     8
#define OFF_DW     12
#define OFF_W1     16
#define OFF_W2     20
#define OFF_T      24
#define OFF_HACT   28
#define OFF_KSZ    32
#define OFF_LOFF   36
#define OFF_LOOPS  40
#define OFF_NLOOPS 44
#endif

.text
.align 2

// =============================================================================
// void awa_win_mul_asm(float* dst, const float* a, const float* b, int n)
//   a0=dst, a1=a, a2=b, a3=n
// =============================================================================
.section .text.awa_win_mul_asm,"ax",%progbits
.p2align 2
.globl awa_win_mul_asm
awa_win_mul_asm:
    blez    a3, .Lwm_done
.Lwm_loop:
    flw     ft0, 0(a1)
    flw     ft1, 0(a2)
    fmul.s  ft0, ft0, ft1
    fsw     ft0, 0(a0)
    addi    a0, a0, 4
    addi    a1, a1, 4
    addi    a2, a2, 4
    addi    a3, a3, -1
    bnez    a3, .Lwm_loop
.Lwm_done:
    ret

// =============================================================================
// void awa_ola_add_asm(float* dst, const float* a, const float* b, int n)
//   a0=dst, a1=a, a2=b, a3=n
// =============================================================================
.section .text.awa_ola_add_asm,"ax",%progbits
.p2align 2
.globl awa_ola_add_asm
awa_ola_add_asm:
    blez    a3, .Loa_done
.Loa_loop:
    flw     ft0, 0(a0)
    flw     ft1, 0(a1)
    flw     ft2, 0(a2)
    fmadd.s ft0, ft1, ft2, ft0
    fsw     ft0, 0(a0)
    addi    a0, a0, 4
    addi    a1, a1, 4
    addi    a2, a2, 4
    addi    a3, a3, -1
    bnez    a3, .Loa_loop
.Loa_done:
    ret

// =============================================================================
// void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n)
//   a0=xr, a1=xi, a2=hr, a3=hi, a4=n
// =============================================================================
.section .text.awa_cmul_inplace_asm,"ax",%progbits
.p2align 2
.globl awa_cmul_inplace_asm
awa_cmul_inplace_asm:
    blez    a4, .Lcm_done
.Lcm_loop:
    flw     ft0, 0(a0)          // xr
    flw     ft1, 0(a1)          // xi
    flw     ft2, 0(a2)          // hr
    flw     ft3, 0(a3)          // hi
    fmul.s  ft4, ft0, ft2
    fnmsub.s ft4, ft1, ft3, ft4 // -(xi*hi) + xr*hr
    fmul.s  ft5, ft0, ft3
    fmadd.s ft5, ft1, ft2, ft5  // xi*hr + xr*hi
    fsw     ft4, 0(a0)
    fsw     ft5, 0(a1)
    addi    a0, a0, 4
    addi    a1, a1, 4
    addi    a2, a2, 4
    addi    a3, a3, 4
    addi    a4, a4, -1
    bnez    a4, .Lcm_loop
.Lcm_done:
    ret

// =============================================================================
// void awa_wt_add_harm_asm(float* wt, int n, const float* params)
//   Tier 2 Zero-FFT MCU & Tier 1 APU harmonic wavetable oscillator!
//   a0=wt, a1=n, a2=params ({amp, c0, s0, cw, sw})
// =============================================================================
.section .text.awa_wt_add_harm_asm,"ax",%progbits
.p2align 2
.globl awa_wt_add_harm_asm
awa_wt_add_harm_asm:
    blez    a1, .Lwt_done
    flw     ft0, 0(a2)          // amp
    flw     ft1, 4(a2)          // cr
    flw     ft2, 8(a2)          // sr
    flw     ft3, 12(a2)         // cw
    flw     ft4, 16(a2)         // sw
.Lwt_loop:
    flw     ft5, 0(a0)
    fmadd.s ft5, ft0, ft1, ft5  // wt[i] += amp * cr
    fsw     ft5, 0(a0)
    fmul.s  ft6, ft1, ft3
    fnmsub.s ft6, ft2, ft4, ft6 // ncr = cr*cw - sr*sw
    fmul.s  ft7, ft1, ft4
    fmadd.s ft2, ft2, ft3, ft7  // sr  = cr*sw + sr*cw
    fmv.s   ft1, ft6
    addi    a0, a0, 4
    addi    a1, a1, -1
    bnez    a1, .Lwt_loop
.Lwt_done:
    ret

// =============================================================================
// void awa_rms_norm_asm(float* x, int T, int D)
//   a0=x, a1=T, a2=D
// =============================================================================
.text
.globl awa_rms_norm_asm
awa_rms_norm_asm:
    blez    a1, .Lrn_done
    fcvt.s.w ft6, a2
    li      t0, 0x3f800000      // 1.0f
    fmv.w.x ft7, t0
    fdiv.s  ft6, ft7, ft6       // invD
    li      t0, 0x34011c00      // 1.2e-7f
    fmv.w.x ft5, t0
    fmv.w.x ft4, zero           // 0.0f
    slli    t3, a2, 2           // D * 4
.Lrn_t:
    mv      t1, a0
    mv      t2, a2
    fmv.s   ft0, ft4
.Lrn_sum:
    flw     ft1, 0(t1)
    fmadd.s ft0, ft1, ft1, ft0
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, .Lrn_sum
    fmadd.s ft0, ft0, ft6, ft5
    fsqrt.s ft0, ft0
    fdiv.s  ft0, ft7, ft0       // inv
    mv      t1, a0
    mv      t2, a2
.Lrn_mul:
    flw     ft1, 0(t1)
    fmul.s  ft1, ft1, ft0
    fsw     ft1, 0(t1)
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, .Lrn_mul
    add     a0, a0, t3
    addi    a1, a1, -1
    bnez    a1, .Lrn_t
.Lrn_done:
    ret

// =============================================================================
// void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s,
//                         int M, int half)
//   a0=re, a1=im, a2=wr_s, a3=wi_s, a4=M, a5=half
// =============================================================================
.section .text.awa_cfft_stage_asm,"ax",%progbits
.p2align 2
.globl awa_cfft_stage_asm
awa_cfft_stage_asm:
    slli    a6, a5, 1           // len = half << 1
    slli    a7, a5, 2           // half * 4
    li      t0, 0               // i = 0
.Lfft_i:
    bge     t0, a4, .Lfft_done
    slli    t1, t0, 2
    add     t2, a0, t1          // ru
    add     t3, a1, t1          // iu
    add     t4, t2, a7          // rv
    add     t5, t3, a7          // iv
    mv      t6, a2              // wr_ptr
    mv      t1, a3              // wi_ptr
    mv      a7, a5              // j = half
.Lfft_j:
    flw     ft0, 0(t6)          // wr
    flw     ft1, 0(t1)          // wi
    flw     ft2, 0(t4)          // vr
    flw     ft3, 0(t5)          // vi
    fmul.s  ft4, ft2, ft0
    fnmsub.s ft4, ft3, ft1, ft4 // tr = vr*wr - vi*wi
    fmul.s  ft5, ft2, ft1
    fmadd.s ft5, ft3, ft0, ft5  // ti = vr*wi + vi*wr
    flw     ft6, 0(t2)          // ur
    flw     ft7, 0(t3)          // ui
    fsub.s  ft2, ft6, ft4
    fsub.s  ft3, ft7, ft5
    fadd.s  ft6, ft6, ft4
    fadd.s  ft7, ft7, ft5
    fsw     ft2, 0(t4)
    fsw     ft3, 0(t5)
    fsw     ft6, 0(t2)
    fsw     ft7, 0(t3)
    addi    t2, t2, 4
    addi    t3, t3, 4
    addi    t4, t4, 4
    addi    t5, t5, 4
    addi    t6, t6, 4
    addi    t1, t1, 4
    addi    a7, a7, -1
    bnez    a7, .Lfft_j
    slli    a7, a5, 2           // restore half*4
    add     t0, t0, a6
    j       .Lfft_i
.Lfft_done:
    ret

// =============================================================================
// void awa_run_stack_d12_asm(const AwaD12Args* args)
//   Register-resident D=12 (252B A26): keeps ALL 12 channels ct[0..11] in fs0..fs11!
// =============================================================================
.text
.globl awa_run_stack_d12_asm
awa_run_stack_d12_asm:
    addi    sp, sp, -(16*PTRSZ + 48 + 48)
    // Stack layout:
    //   [0 .. 47]                        : g1[0..11] (48 B)
    //   [48 .. 95]                       : saved fs0..fs11 (48 B)
    //   [96 .. 96 + 13*PTRSZ - 1]        : saved ra, s0..s11
    fsw     fs0,  48(sp)
    fsw     fs1,  52(sp)
    fsw     fs2,  56(sp)
    fsw     fs3,  60(sp)
    fsw     fs4,  64(sp)
    fsw     fs5,  68(sp)
    fsw     fs6,  72(sp)
    fsw     fs7,  76(sp)
    fsw     fs8,  80(sp)
    fsw     fs9,  84(sp)
    fsw     fs10, 88(sp)
    fsw     fs11, 92(sp)
    SPTR    ra,  (96 + 0*PTRSZ)(sp)
    SPTR    s0,  (96 + 1*PTRSZ)(sp)
    SPTR    s1,  (96 + 2*PTRSZ)(sp)
    SPTR    s2,  (96 + 3*PTRSZ)(sp)
    SPTR    s3,  (96 + 4*PTRSZ)(sp)
    SPTR    s4,  (96 + 5*PTRSZ)(sp)
    SPTR    s5,  (96 + 6*PTRSZ)(sp)
    SPTR    s6,  (96 + 7*PTRSZ)(sp)
    SPTR    s7,  (96 + 8*PTRSZ)(sp)
    SPTR    s8,  (96 + 9*PTRSZ)(sp)
    SPTR    s9,  (96 + 10*PTRSZ)(sp)
    SPTR    s10, (96 + 11*PTRSZ)(sp)
    SPTR    s11, (96 + 12*PTRSZ)(sp)

    mv      s0, a0              // args
    LPTR    s1, OFF_H(s0)       // h
    LPTR    s2, OFF_RBUF(s0)    // r_buf
    LPTR    s3, OFF_GB(s0)      // gb
    LPTR    s4, OFF_DW(s0)      // dw_T
    LPTR    s5, OFF_W1(s0)      // w1_T
    LPTR    s6, OFF_W2(s0)      // w2
    lw      s7, OFF_T(s0)       // T
    lw      s8, OFF_HACT(s0)    // H_act
    lw      s9, OFF_KSZ(s0)     // ksz
    srli    s10, s9, 1          // hk = ksz >> 1

    li      t0, 0x3daaaaab      // 1/12
    fmv.w.x fa5, t0
    li      t0, 0x34011c00      // 1.2e-7
    fmv.w.x fa6, t0
    li      t0, 0x3f800000      // 1.0f
    fmv.w.x fa7, t0
    fmv.w.x fa4, zero           // 0.0f

    li      s11, 0              // l = 0
.Ld12_loop:
    lw      t0, OFF_LOOPS(s0)
    bge     s11, t0, .Ld12_done

    // dil = 1 << (l % 3)
    li      t1, 3
    remu    t2, s11, t1
    li      a5, 1
    sll     a5, a5, t2          // a5 = dil

    lw      t1, OFF_LOFF(s0)
    add     t1, t1, s11
    li      t2, 48
    mul     t3, t1, t2
    add     a1, s3, t3          // g_ptr
    lw      t4, OFF_NLOOPS(s0)
    add     t1, t1, t4
    mul     t3, t1, t2
    add     a2, s3, t3          // b_ptr

    // g1[0..11] = 1 + g[0..11] -> [0..44](sp), b[0..11] -> fs0..fs11
    mv      t1, a1
    mv      t2, sp
    li      t3, 12
.Ld12_g1:
    flw     ft0, 0(t1)
    fadd.s  ft0, ft0, fa7
    fsw     ft0, 0(t2)
    addi    t1, t1, 4
    addi    t2, t2, 4
    addi    t3, t3, -1
    bnez    t3, .Ld12_g1

    flw     fs0,  0(a2)
    flw     fs1,  4(a2)
    flw     fs2,  8(a2)
    flw     fs3,  12(a2)
    flw     fs4,  16(a2)
    flw     fs5,  20(a2)
    flw     fs6,  24(a2)
    flw     fs7,  28(a2)
    flw     fs8,  32(a2)
    flw     fs9,  36(a2)
    flw     fs10, 40(a2)
    flw     fs11, 44(a2)

    // Pass 1: RMSNorm + FiLM over t = 0..T-1
    mv      a1, s1              // ht
    mv      a2, s2              // rt
    mv      a3, s7              // cnt = T
.Ld12_norm:
    flw     ft0,  0(a1)
    flw     ft1,  4(a1)
    flw     ft2,  8(a1)
    flw     ft3,  12(a1)
    flw     ft4,  16(a1)
    flw     ft5,  20(a1)
    flw     ft6,  24(a1)
    flw     ft7,  28(a1)
    flw     ft8,  32(a1)
    flw     ft9,  36(a1)
    flw     ft10, 40(a1)
    flw     ft11, 44(a1)
    fmul.s  fa0, ft0, ft0
    fmadd.s fa0, ft1, ft1, fa0
    fmadd.s fa0, ft2, ft2, fa0
    fmadd.s fa0, ft3, ft3, fa0
    fmadd.s fa0, ft4, ft4, fa0
    fmadd.s fa0, ft5, ft5, fa0
    fmadd.s fa0, ft6, ft6, fa0
    fmadd.s fa0, ft7, ft7, fa0
    fmadd.s fa0, ft8, ft8, fa0
    fmadd.s fa0, ft9, ft9, fa0
    fmadd.s fa0, ft10, ft10, fa0
    fmadd.s fa0, ft11, ft11, fa0
    fmadd.s fa0, fa0, fa5, fa6
    fsqrt.s fa0, fa0
    fdiv.s  fa0, fa7, fa0       // inv

    flw     fa1, 0(sp);  fmul.s fa1, fa1, fa0; fmadd.s ft0,  ft0,  fa1, fs0;  fsw ft0,  0(a2)
    flw     fa1, 4(sp);  fmul.s fa1, fa1, fa0; fmadd.s ft1,  ft1,  fa1, fs1;  fsw ft1,  4(a2)
    flw     fa1, 8(sp);  fmul.s fa1, fa1, fa0; fmadd.s ft2,  ft2,  fa1, fs2;  fsw ft2,  8(a2)
    flw     fa1, 12(sp); fmul.s fa1, fa1, fa0; fmadd.s ft3,  ft3,  fa1, fs3;  fsw ft3,  12(a2)
    flw     fa1, 16(sp); fmul.s fa1, fa1, fa0; fmadd.s ft4,  ft4,  fa1, fs4;  fsw ft4,  16(a2)
    flw     fa1, 20(sp); fmul.s fa1, fa1, fa0; fmadd.s ft5,  ft5,  fa1, fs5;  fsw ft5,  20(a2)
    flw     fa1, 24(sp); fmul.s fa1, fa1, fa0; fmadd.s ft6,  ft6,  fa1, fs6;  fsw ft6,  24(a2)
    flw     fa1, 28(sp); fmul.s fa1, fa1, fa0; fmadd.s ft7,  ft7,  fa1, fs7;  fsw ft7,  28(a2)
    flw     fa1, 32(sp); fmul.s fa1, fa1, fa0; fmadd.s ft8,  ft8,  fa1, fs8;  fsw ft8,  32(a2)
    flw     fa1, 36(sp); fmul.s fa1, fa1, fa0; fmadd.s ft9,  ft9,  fa1, fs9;  fsw ft9,  36(a2)
    flw     fa1, 40(sp); fmul.s fa1, fa1, fa0; fmadd.s ft10, ft10, fa1, fs10; fsw ft10, 40(a2)
    flw     fa1, 44(sp); fmul.s fa1, fa1, fa0; fmadd.s ft11, ft11, fa1, fs11; fsw ft11, 44(a2)

    addi    a1, a1, 48
    addi    a2, a2, 48
    addi    a3, a3, -1
    bnez    a3, .Ld12_norm

    // Pass 2: Register-resident DWConv + Fused ReLU-skip FFN (ct[0..11] in fs0..fs11!)
    mv      a1, s1              // ht = h
    li      a2, 0               // t = 0
.Ld12_t:
    bge     a2, s7, .Ld12_next_l

    fmv.s   fs0,  fa4
    fmv.s   fs1,  fa4
    fmv.s   fs2,  fa4
    fmv.s   fs3,  fa4
    fmv.s   fs4,  fa4
    fmv.s   fs5,  fa4
    fmv.s   fs6,  fa4
    fmv.s   fs7,  fa4
    fmv.s   fs8,  fa4
    fmv.s   fs9,  fa4
    fmv.s   fs10, fa4
    fmv.s   fs11, fa4

    li      t0, 0               // j = 0
    mv      t1, s4              // dwj = dw_T
.Ld12_dw:
    sub     t2, t0, s10         // j - hk
    mul     t2, t2, a5          // * dil
    add     t2, t2, a2          // s = t + (j-hk)*dil
    bgeu    t2, s7, .Ld12_dw_skip
    li      t3, 48
    mul     t3, t2, t3
    add     t3, s2, t3          // rs = r_buf + s*48
    flw ft0, 0(t3);  flw fa0, 0(t1);  fmadd.s fs0,  ft0, fa0, fs0
    flw ft1, 4(t3);  flw fa1, 4(t1);  fmadd.s fs1,  ft1, fa1, fs1
    flw ft2, 8(t3);  flw fa2, 8(t1);  fmadd.s fs2,  ft2, fa2, fs2
    flw ft3, 12(t3); flw fa3, 12(t1); fmadd.s fs3,  ft3, fa3, fs3
    flw ft4, 16(t3); flw fa0, 16(t1); fmadd.s fs4,  ft4, fa0, fs4
    flw ft5, 20(t3); flw fa1, 20(t1); fmadd.s fs5,  ft5, fa1, fs5
    flw ft6, 24(t3); flw fa2, 24(t1); fmadd.s fs6,  ft6, fa2, fs6
    flw ft7, 28(t3); flw fa3, 28(t1); fmadd.s fs7,  ft7, fa3, fs7
    flw ft8, 32(t3); flw fa0, 32(t1); fmadd.s fs8,  ft8, fa0, fs8
    flw ft9, 36(t3); flw fa1, 36(t1); fmadd.s fs9,  ft9, fa1, fs9
    flw ft10,40(t3); flw fa2, 40(t1); fmadd.s fs10, ft10,fa2, fs10
    flw ft11,44(t3); flw fa3, 44(t1); fmadd.s fs11, ft11,fa3, fs11
.Ld12_dw_skip:
    addi    t1, t1, 48
    addi    t0, t0, 1
    blt     t0, s9, .Ld12_dw

    // Load ht[0..11] into ft0..ft11 for FFN accumulation!
    blez    s8, .Ld12_ffn_done
    flw     ft0,  0(a1)
    flw     ft1,  4(a1)
    flw     ft2,  8(a1)
    flw     ft3,  12(a1)
    flw     ft4,  16(a1)
    flw     ft5,  20(a1)
    flw     ft6,  24(a1)
    flw     ft7,  28(a1)
    flw     ft8,  32(a1)
    flw     ft9,  36(a1)
    flw     ft10, 40(a1)
    flw     ft11, 44(a1)

    mv      t0, s8              // j = H_act
    mv      t1, s5              // w1j = w1_T
    mv      t2, s6              // w2j = w2
.Ld12_ffn:
    flw fa0, 0(t1);  fmul.s  fa1, fs0,  fa0
    flw fa0, 4(t1);  fmadd.s fa1, fs1,  fa0, fa1
    flw fa0, 8(t1);  fmadd.s fa1, fs2,  fa0, fa1
    flw fa0, 12(t1); fmadd.s fa1, fs3,  fa0, fa1
    flw fa0, 16(t1); fmadd.s fa1, fs4,  fa0, fa1
    flw fa0, 20(t1); fmadd.s fa1, fs5,  fa0, fa1
    flw fa0, 24(t1); fmadd.s fa1, fs6,  fa0, fa1
    flw fa0, 28(t1); fmadd.s fa1, fs7,  fa0, fa1
    flw fa0, 32(t1); fmadd.s fa1, fs8,  fa0, fa1
    flw fa0, 36(t1); fmadd.s fa1, fs9,  fa0, fa1
    flw fa0, 40(t1); fmadd.s fa1, fs10, fa0, fa1
    flw fa0, 44(t1); fmadd.s fa1, fs11, fa0, fa1
    fle.s   t3, fa1, fa4        // acc <= 0.0f?
    bnez    t3, .Ld12_ffn_skip
    flw fa0, 0(t2);  fmadd.s ft0,  fa1, fa0, ft0
    flw fa0, 4(t2);  fmadd.s ft1,  fa1, fa0, ft1
    flw fa0, 8(t2);  fmadd.s ft2,  fa1, fa0, ft2
    flw fa0, 12(t2); fmadd.s ft3,  fa1, fa0, ft3
    flw fa0, 16(t2); fmadd.s ft4,  fa1, fa0, ft4
    flw fa0, 20(t2); fmadd.s ft5,  fa1, fa0, ft5
    flw fa0, 24(t2); fmadd.s ft6,  fa1, fa0, ft6
    flw fa0, 28(t2); fmadd.s ft7,  fa1, fa0, ft7
    flw fa0, 32(t2); fmadd.s ft8,  fa1, fa0, ft8
    flw fa0, 36(t2); fmadd.s ft9,  fa1, fa0, ft9
    flw fa0, 40(t2); fmadd.s ft10, fa1, fa0, ft10
    flw fa0, 44(t2); fmadd.s ft11, fa1, fa0, ft11
.Ld12_ffn_skip:
    addi    t1, t1, 48
    addi    t2, t2, 48
    addi    t0, t0, -1
    bnez    t0, .Ld12_ffn

    fsw     ft0,  0(a1)
    fsw     ft1,  4(a1)
    fsw     ft2,  8(a1)
    fsw     ft3,  12(a1)
    fsw     ft4,  16(a1)
    fsw     ft5,  20(a1)
    fsw     ft6,  24(a1)
    fsw     ft7,  28(a1)
    fsw     ft8,  32(a1)
    fsw     ft9,  36(a1)
    fsw     ft10, 40(a1)
    fsw     ft11, 44(a1)
.Ld12_ffn_done:
    addi    a1, a1, 48
    addi    a2, a2, 1
    j       .Ld12_t

.Ld12_next_l:
    addi    s11, s11, 1
    j       .Ld12_loop

.Ld12_done:
    mv      a0, s1
    mv      a1, s7
    li      a2, 12
    call    awa_rms_norm_asm

    flw     fs0,  48(sp)
    flw     fs1,  52(sp)
    flw     fs2,  56(sp)
    flw     fs3,  60(sp)
    flw     fs4,  64(sp)
    flw     fs5,  68(sp)
    flw     fs6,  72(sp)
    flw     fs7,  76(sp)
    flw     fs8,  80(sp)
    flw     fs9,  84(sp)
    flw     fs10, 88(sp)
    flw     fs11, 92(sp)
    LPTR    ra,  (96 + 0*PTRSZ)(sp)
    LPTR    s0,  (96 + 1*PTRSZ)(sp)
    LPTR    s1,  (96 + 2*PTRSZ)(sp)
    LPTR    s2,  (96 + 3*PTRSZ)(sp)
    LPTR    s3,  (96 + 4*PTRSZ)(sp)
    LPTR    s4,  (96 + 5*PTRSZ)(sp)
    LPTR    s5,  (96 + 6*PTRSZ)(sp)
    LPTR    s6,  (96 + 7*PTRSZ)(sp)
    LPTR    s7,  (96 + 8*PTRSZ)(sp)
    LPTR    s8,  (96 + 9*PTRSZ)(sp)
    LPTR    s9,  (96 + 10*PTRSZ)(sp)
    LPTR    s10, (96 + 11*PTRSZ)(sp)
    LPTR    s11, (96 + 12*PTRSZ)(sp)
    addi    sp, sp, (16*PTRSZ + 48 + 48)
    ret
