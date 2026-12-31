// Hand-crafted ARM Cortex-M4F / M7 / M33 (Thumb-2 + FPv4-SP) Assembly Hot Kernels for awa-tts
// Target MCUs: STM32F4/F7/H7, RP2350 (Pico 2), nRF52/nRF53, Teensy 4, NXP i.MX RT
// ABI: AAPCS-VFP (hard-float or softfp — zero FP register arguments needed!)
// Total footprint: < 900 B Flash, register-resident D=12 (ct[0..11] in s16..s27, ZERO stack spill!)
.syntax unified
.thumb
.fpu fpv4-sp-d16

.text
.align 2

// =============================================================================
// void awa_win_mul_asm(float* dst, const float* a, const float* b, int n)
//   r0=dst, r1=a, r2=b, r3=n
// =============================================================================
.section .text.awa_win_mul_asm,"ax",%progbits
.p2align 2
.globl awa_win_mul_asm
.thumb_func
awa_win_mul_asm:
    cbz     r3, .Lwm_done
.Lwm_loop:
    vldmia  r1!, {s0}
    vldmia  r2!, {s1}
    vmul.f32 s0, s0, s1
    vstmia  r0!, {s0}
    subs    r3, r3, #1
    bne     .Lwm_loop
.Lwm_done:
    bx      lr

// =============================================================================
// void awa_ola_add_asm(float* dst, const float* a, const float* b, int n)
//   r0=dst, r1=a, r2=b, r3=n
// =============================================================================
.section .text.awa_ola_add_asm,"ax",%progbits
.p2align 2
.globl awa_ola_add_asm
.thumb_func
awa_ola_add_asm:
    cbz     r3, .Loa_done
.Loa_loop:
    vldr    s0, [r0]
    vldmia  r1!, {s1}
    vldmia  r2!, {s2}
    vfma.f32 s0, s1, s2
    vstmia  r0!, {s0}
    subs    r3, r3, #1
    bne     .Loa_loop
.Loa_done:
    bx      lr

// =============================================================================
// void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n)
//   r0=xr, r1=xi, r2=hr, r3=hi, [sp,#0]=n
// =============================================================================
.section .text.awa_cmul_inplace_asm,"ax",%progbits
.p2align 2
.globl awa_cmul_inplace_asm
.thumb_func
awa_cmul_inplace_asm:
    ldr     r12, [sp, #0]
    cmp     r12, #0
    ble     .Lcm_done
.Lcm_loop:
    vldr    s0, [r0]            // xr
    vldr    s1, [r1]            // xi
    vldmia  r2!, {s2}           // hr
    vldmia  r3!, {s3}           // hi
    vmul.f32 s4, s0, s2
    vfms.f32 s4, s1, s3         // xr*hr - xi*hi
    vmul.f32 s5, s0, s3
    vfma.f32 s5, s1, s2         // xr*hi + xi*hr
    vstmia  r0!, {s4}
    vstmia  r1!, {s5}
    subs    r12, r12, #1
    bne     .Lcm_loop
.Lcm_done:
    bx      lr

// =============================================================================
// void awa_wt_add_harm_asm(float* wt, int n, const float* params)
//   Tier 2 Zero-FFT MCU & Tier 1 APU harmonic wavetable oscillator!
//   r0=wt, r1=n, r2=params ({amp, c0, s0, cw, sw})
// =============================================================================
.section .text.awa_wt_add_harm_asm,"ax",%progbits
.p2align 2
.globl awa_wt_add_harm_asm
.thumb_func
awa_wt_add_harm_asm:
    cbz     r1, .Lwt_done
    vldmia  r2, {s0-s4}         // s0=amp, s1=cr, s2=sr, s3=cw, s4=sw
.Lwt_loop:
    vldr    s5, [r0]
    vfma.f32 s5, s0, s1         // wt[i] += amp * cr
    vstmia  r0!, {s5}
    vmul.f32 s6, s1, s3
    vfms.f32 s6, s2, s4         // ncr = cr*cw - sr*sw
    vmul.f32 s7, s1, s4
    vfma.f32 s7, s2, s3         // nsr = cr*sw + sr*cw
    vmov.f32 s1, s6
    vmov.f32 s2, s7
    subs    r1, r1, #1
    bne     .Lwt_loop
.Lwt_done:
    bx      lr

// =============================================================================
// void awa_rms_norm_asm(float* x, int T, int D)
//   r0=x, r1=T, r2=D
// =============================================================================
.text
.globl awa_rms_norm_asm
.thumb_func
awa_rms_norm_asm:
    cbz     r1, .Lrn_done
    push    {r4, lr}
    vmov    s6, r2
    vcvt.f32.s32 s6, s6
    vmov.f32 s7, #1.0
    vdiv.f32 s6, s7, s6         // invD = 1.0f / D
    vldr    s5, .Lconst_eps     // 1.2e-7f
    movw    r12, #0
.Lrn_t2:
    mov     r3, r0
    mov     r4, r2
    vmov    s0, r12             // 0.0f
.Lrn_sum:
    vldmia  r3!, {s1}
    vfma.f32 s0, s1, s1
    subs    r4, r4, #1
    bne     .Lrn_sum
    vmov.f32 s1, s5             // 1.2e-7f
    vfma.f32 s1, s0, s6         // sum * invD + 1.2e-7f
    vsqrt.f32 s1, s1
    vdiv.f32 s1, s7, s1         // inv
    mov     r3, r0
    mov     r4, r2
.Lrn_mul:
    vldr    s2, [r3]
    vmul.f32 s2, s2, s1
    vstmia  r3!, {s2}
    subs    r4, r4, #1
    bne     .Lrn_mul
    add     r0, r0, r2, lsl #2
    subs    r1, r1, #1
    bne     .Lrn_t2
    pop     {r4, pc}
.Lrn_done:
    bx      lr

// =============================================================================
// void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s,
//                         int M, int half)
//   r0=re, r1=im, r2=wr_s, r3=wi_s, [sp,#0]=M, [sp,#4]=half
// =============================================================================
.section .text.awa_cfft_stage_asm,"ax",%progbits
.p2align 2
.globl awa_cfft_stage_asm
.thumb_func
awa_cfft_stage_asm:
    push    {r4-r11, lr}
    ldr     r4, [sp, #36]       // M
    ldr     r5, [sp, #40]       // half
    lsl     r6, r5, #1          // len = half << 1
    movs    r7, #0              // i = 0
.Lfft_i:
    cmp     r7, r4
    bge     .Lfft_done
    add     r8, r0, r7, lsl #2  // ru
    add     r9, r1, r7, lsl #2  // iu
    add     r10, r8, r5, lsl #2 // rv
    add     r11, r9, r5, lsl #2 // iv
    mov     r12, r2             // wr_ptr
    mov     lr, r3              // wi_ptr
    push    {r7}
    mov     r7, r5              // j = half
.Lfft_j:
    vldmia  r12!, {s0}          // wr
    vldmia  lr!, {s1}           // wi
    vldr    s2, [r10]           // vr
    vldr    s3, [r11]           // vi
    vmul.f32 s4, s2, s0
    vfms.f32 s4, s3, s1         // tr = vr*wr - vi*wi
    vmul.f32 s5, s2, s1
    vfma.f32 s5, s3, s0         // ti = vr*wi + vi*wr
    vldr    s6, [r8]            // ur
    vldr    s7, [r9]            // ui
    vsub.f32 s2, s6, s4
    vsub.f32 s3, s7, s5
    vadd.f32 s6, s6, s4
    vadd.f32 s7, s7, s5
    vstmia  r10!, {s2}
    vstmia  r11!, {s3}
    vstmia  r8!, {s6}
    vstmia  r9!, {s7}
    subs    r7, r7, #1
    bne     .Lfft_j
    pop     {r7}
    add     r7, r7, r6
    b       .Lfft_i
.Lfft_done:
    pop     {r4-r11, pc}

// =============================================================================
// void awa_run_stack_d12_asm(const AwaD12Args* args)
//   Register-resident D=12 (252B A26): keeps ct[0..11] in s16..s27 (ZERO stack spill!)
//   32-bit offsets: 0=h, 4=r_buf, 8=gb, 12=dw_T, 16=w1_T, 20=w2,
//                   24=T, 28=H_act, 32=ksz, 36=loop_off, 40=loops, 44=n_loops
// =============================================================================
.text
.globl awa_run_stack_d12_asm
.thumb_func
awa_run_stack_d12_asm:
    push    {r4-r11, lr}
    vpush   {s16-s31}
    sub     sp, sp, #64         // local stack: [0..47]=g1[12], [48]=args, [52]=l, [56]=dil, [60]=t

    str     r0, [sp, #48]       // save args ptr
    ldr     r4, [r0, #0]        // r4 = h
    ldr     r5, [r0, #4]        // r5 = r_buf
    ldr     r6, [r0, #24]       // r6 = T
    vldr    s28, .Lconst_inv12  // 1/12
    vldr    s29, .Lconst_eps    // 1.2e-7
    vmov.f32 s30, #1.0

    movs    r7, #0              // l = 0
.Ld12_loop:
    ldr     r0, [sp, #48]
    ldr     r1, [r0, #40]       // loops
    cmp     r7, r1
    bge     .Ld12_done
    str     r7, [sp, #52]

    // dil = 1 << (l % 3)
    movs    r2, #3
    udiv    r3, r7, r2
    mls     r3, r3, r2, r7
    movs    r2, #1
    lsl     r2, r2, r3
    str     r2, [sp, #56]

    // g_ptr = gb + (loop_off + l)*48, b_ptr = gb + (n_loops + loop_off + l)*48
    ldr     r1, [r0, #36]       // loop_off
    add     r1, r1, r7
    movs    r2, #48
    mul     r3, r1, r2
    ldr     r8, [r0, #8]        // gb
    add     r9, r8, r3          // g_ptr
    ldr     r3, [r0, #44]       // n_loops
    add     r1, r1, r3
    mul     r3, r1, r2
    add     r10, r8, r3         // b_ptr

    // Precompute g1[0..11] = 1 + g[0..11] into [sp..sp+44] & load b[0..11] into s16..s27
    vldmia  r9, {s0-s11}
    vadd.f32 s0,  s0,  s30
    vadd.f32 s1,  s1,  s30
    vadd.f32 s2,  s2,  s30
    vadd.f32 s3,  s3,  s30
    vadd.f32 s4,  s4,  s30
    vadd.f32 s5,  s5,  s30
    vadd.f32 s6,  s6,  s30
    vadd.f32 s7,  s7,  s30
    vadd.f32 s8,  s8,  s30
    vadd.f32 s9,  s9,  s30
    vadd.f32 s10, s10, s30
    vadd.f32 s11, s11, s30
    mov     r11, sp
    vstmia  r11, {s0-s11}
    vldmia  r10, {s16-s27}      // b[0..11] in s16..s27

    // Pass 1: RMSNorm + FiLM over t = 0..T-1
    mov     r8, r4              // ht
    mov     r9, r5              // rt
    mov     r10, r6             // cnt = T
.Ld12_norm:
    vldmia  r8!, {s0-s11}
    vmul.f32 s12, s0, s0
    vfma.f32 s12, s1, s1
    vfma.f32 s12, s2, s2
    vfma.f32 s12, s3, s3
    vfma.f32 s12, s4, s4
    vfma.f32 s12, s5, s5
    vfma.f32 s12, s6, s6
    vfma.f32 s12, s7, s7
    vfma.f32 s12, s8, s8
    vfma.f32 s12, s9, s9
    vfma.f32 s12, s10, s10
    vfma.f32 s12, s11, s11
    vmov.f32 s13, s29           // eps
    vfma.f32 s13, s12, s28      // sum * (1/12) + eps
    vsqrt.f32 s13, s13
    vdiv.f32 s12, s30, s13      // inv

    mov     r11, sp
    vldmia  r11!, {s13-s15}
    vmul.f32 s13, s13, s12
    vmul.f32 s14, s14, s12
    vmul.f32 s15, s15, s12
    vmul.f32 s0, s0, s13
    vmul.f32 s1, s1, s14
    vmul.f32 s2, s2, s15
    vadd.f32 s0, s0, s16
    vadd.f32 s1, s1, s17
    vadd.f32 s2, s2, s18

    vldmia  r11!, {s13-s15}
    vmul.f32 s13, s13, s12
    vmul.f32 s14, s14, s12
    vmul.f32 s15, s15, s12
    vmul.f32 s3, s3, s13
    vmul.f32 s4, s4, s14
    vmul.f32 s5, s5, s15
    vadd.f32 s3, s3, s19
    vadd.f32 s4, s4, s20
    vadd.f32 s5, s5, s21

    vldmia  r11!, {s13-s15}
    vmul.f32 s13, s13, s12
    vmul.f32 s14, s14, s12
    vmul.f32 s15, s15, s12
    vmul.f32 s6, s6, s13
    vmul.f32 s7, s7, s14
    vmul.f32 s8, s8, s15
    vadd.f32 s6, s6, s22
    vadd.f32 s7, s7, s23
    vadd.f32 s8, s8, s24

    vldmia  r11!, {s13-s15}
    vmul.f32 s13, s13, s12
    vmul.f32 s14, s14, s12
    vmul.f32 s15, s15, s12
    vmul.f32 s9,  s9,  s13
    vmul.f32 s10, s10, s14
    vmul.f32 s11, s11, s15
    vadd.f32 s9,  s9,  s25
    vadd.f32 s10, s10, s26
    vadd.f32 s11, s11, s27

    vstmia  r9!, {s0-s11}
    subs    r10, r10, #1
    bne     .Ld12_norm

    // Pass 2: Register-resident DWConv + ReLU-skip FFN (ct[0..11] in s16..s27!)
    mov     r8, r4              // ht = h
    movs    r9, #0              // t = 0
.Ld12_t:
    cmp     r9, r6
    bge     .Ld12_next_l
    str     r9, [sp, #60]

    // Zero ct[0..11] in s16..s27
    movs    r0, #0
    vmov    s16, r0
    vmov    s17, r0
    vmov    s18, r0
    vmov    s19, r0
    vmov    s20, r0
    vmov    s21, r0
    vmov    s22, r0
    vmov    s23, r0
    vmov    s24, r0
    vmov    s25, r0
    vmov    s26, r0
    vmov    s27, r0

    ldr     r0, [sp, #48]       // args
    ldr     r1, [r0, #12]       // dw_T
    ldr     r2, [r0, #32]       // ksz
    lsr     r3, r2, #1          // hk
    ldr     r10, [sp, #56]      // dil
    movs    r11, #0             // j = 0
.Ld12_dw:
    sub     r12, r11, r3        // j - hk
    mla     r12, r12, r10, r9   // s = t + (j - hk)*dil
    cmp     r12, r6             // unsigned s < T?
    bhs     .Ld12_dw_skip
    movs    lr, #48
    mla     lr, r12, lr, r5     // rs = r_buf + s*48
    vldmia  lr, {s0-s11}
    mov     lr, r1              // dwj
    vldmia  lr!, {s12-s15}
    vfma.f32 s16, s0, s12
    vfma.f32 s17, s1, s13
    vfma.f32 s18, s2, s14
    vfma.f32 s19, s3, s15
    vldmia  lr!, {s12-s15}
    vfma.f32 s20, s4, s12
    vfma.f32 s21, s5, s13
    vfma.f32 s22, s6, s14
    vfma.f32 s23, s7, s15
    vldmia  lr!, {s12-s15}
    vfma.f32 s24, s8, s12
    vfma.f32 s25, s9, s13
    vfma.f32 s26, s10, s14
    vfma.f32 s27, s11, s15
.Ld12_dw_skip:
    add     r1, r1, #48
    adds    r11, r11, #1
    cmp     r11, r2
    blt     .Ld12_dw

    // FFN: ct[0..11] still live in s16..s27!
    ldr     r0, [sp, #48]
    ldr     r11, [r0, #28]      // H_act
    cmp     r11, #0
    beq     .Ld12_ffn_done
    ldr     r1, [r0, #16]       // w1_T
    ldr     r2, [r0, #20]       // w2
.Ld12_ffn:
    vldmia  r1!, {s0-s11}       // w1j[0..11]
    vmul.f32 s12, s16, s0
    vfma.f32 s12, s17, s1
    vfma.f32 s12, s18, s2
    vfma.f32 s12, s19, s3
    vfma.f32 s12, s20, s4
    vfma.f32 s12, s21, s5
    vfma.f32 s12, s22, s6
    vfma.f32 s12, s23, s7
    vfma.f32 s12, s24, s8
    vfma.f32 s12, s25, s9
    vfma.f32 s12, s26, s10
    vfma.f32 s12, s27, s11
    vcmp.f32 s12, #0.0
    vmrs    APSR_nzcv, FPSCR
    ble     .Ld12_ffn_skip
    vldmia  r8, {s0-s11}        // ht[0..11]
    mov     lr, r2
    vldmia  lr!, {s13-s15}
    vfma.f32 s0, s12, s13
    vfma.f32 s1, s12, s14
    vfma.f32 s2, s12, s15
    vldmia  lr!, {s13-s15}
    vfma.f32 s3, s12, s13
    vfma.f32 s4, s12, s14
    vfma.f32 s5, s12, s15
    vldmia  lr!, {s13-s15}
    vfma.f32 s6, s12, s13
    vfma.f32 s7, s12, s14
    vfma.f32 s8, s12, s15
    vldmia  lr!, {s13-s15}
    vfma.f32 s9,  s12, s13
    vfma.f32 s10, s12, s14
    vfma.f32 s11, s12, s15
    vstmia  r8, {s0-s11}
.Ld12_ffn_skip:
    add     r2, r2, #48
    subs    r11, r11, #1
    bne     .Ld12_ffn
.Ld12_ffn_done:
    add     r8, r8, #48
    ldr     r9, [sp, #60]
    adds    r9, r9, #1
    b       .Ld12_t

.Ld12_next_l:
    ldr     r7, [sp, #52]
    adds    r7, r7, #1
    b       .Ld12_loop

.Ld12_done:
    mov     r0, r4
    mov     r1, r6
    movs    r2, #12
    bl      awa_rms_norm_asm

    add     sp, sp, #64
    vpop    {s16-s31}
    pop     {r4-r11, pc}

.align 2
.Lconst_inv12:
    .word   0x3daaaaab          // 1.0f / 12.0f
.Lconst_eps:
    .word   0x34011c00          // 1.2e-7f
