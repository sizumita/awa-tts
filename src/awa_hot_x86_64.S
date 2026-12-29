// Hand-crafted x86-64 SSE2 Assembly Hot Kernels for awa-tts (Linux / macOS x86-64 SBCs & PCs)
// SysV ABI (rdi, rsi, rdx, rcx, r8, r9), Mach-O & Linux ELF portable, strict baseline SSE2 (no AVX required!)
// Register-resident D=12 (252B A26): keeps ct[0..11] in xmm4..xmm6 & ht[0..11] in xmm7..xmm9!
.intel_syntax noprefix

#if defined(__APPLE__)
#define SYM(name) _##name
.section __TEXT,__const
#else
#define SYM(name) name
.section .rodata
#endif
.align 16
.Lx86_one:
    .float 1.0, 1.0, 1.0, 1.0
.Lx86_inv12:
    .float 0.0833333358
.Lx86_eps:
    .float 1.2e-7

.text
.align 16

// =============================================================================
// void awa_win_mul_asm(float* dst, const float* a, const float* b, int n)  (n % 4 == 0)
//   rdi=dst, rsi=a, rdx=b, ecx=n
// =============================================================================
.globl SYM(awa_win_mul_asm)
SYM(awa_win_mul_asm):
    test    ecx, ecx
    jle     .Lwm_done
.Lwm_loop:
    movups  xmm0, [rsi]
    movups  xmm1, [rdx]
    mulps   xmm0, xmm1
    movups  [rdi], xmm0
    add     rdi, 16
    add     rsi, 16
    add     rdx, 16
    sub     ecx, 4
    jg      .Lwm_loop
.Lwm_done:
    ret

// =============================================================================
// void awa_ola_add_asm(float* dst, const float* a, const float* b, int n)  (n % 4 == 0)
// =============================================================================
.globl SYM(awa_ola_add_asm)
SYM(awa_ola_add_asm):
    test    ecx, ecx
    jle     .Loa_done
.Loa_loop:
    movups  xmm0, [rsi]
    movups  xmm1, [rdx]
    mulps   xmm0, xmm1
    movups  xmm2, [rdi]
    addps   xmm2, xmm0
    movups  [rdi], xmm2
    add     rdi, 16
    add     rsi, 16
    add     rdx, 16
    sub     ecx, 4
    jg      .Loa_loop
.Loa_done:
    ret

// =============================================================================
// void awa_cmul_inplace_asm(float* xr, float* xi, const float* hr, const float* hi, int n)
//   rdi=xr, rsi=xi, rdx=hr, rcx=hi, r8d=n
// =============================================================================
.globl SYM(awa_cmul_inplace_asm)
SYM(awa_cmul_inplace_asm):
    mov     eax, r8d
    shr     eax, 2
    test    eax, eax
    jz      .Lcm_tail
.Lcm_loop:
    movups  xmm0, [rdi]
    movups  xmm1, [rsi]
    movups  xmm2, [rdx]
    movups  xmm3, [rcx]
    movaps  xmm4, xmm0
    mulps   xmm4, xmm2
    movaps  xmm5, xmm1
    mulps   xmm5, xmm3
    subps   xmm4, xmm5
    mulps   xmm0, xmm3
    mulps   xmm1, xmm2
    addps   xmm0, xmm1
    movups  [rdi], xmm4
    movups  [rsi], xmm0
    add     rdi, 16
    add     rsi, 16
    add     rdx, 16
    add     rcx, 16
    dec     eax
    jnz     .Lcm_loop
.Lcm_tail:
    and     r8d, 3
    jz      .Lcm_done
.Lcm_tloop:
    movss   xmm0, [rdi]
    movss   xmm1, [rsi]
    movss   xmm2, [rdx]
    movss   xmm3, [rcx]
    movss   xmm4, xmm0
    mulss   xmm4, xmm2
    movss   xmm5, xmm1
    mulss   xmm5, xmm3
    subss   xmm4, xmm5
    mulss   xmm0, xmm3
    mulss   xmm1, xmm2
    addss   xmm0, xmm1
    movss   [rdi], xmm4
    movss   [rsi], xmm0
    add     rdi, 4
    add     rsi, 4
    add     rdx, 4
    add     rcx, 4
    dec     r8d
    jnz     .Lcm_tloop
.Lcm_done:
    ret

// =============================================================================
// void awa_wt_add_harm_asm(float* wt, int n, const float* params)
//   rdi=wt, esi=n, rdx=params ({amp, c0, s0, cw, sw})
// =============================================================================
.globl SYM(awa_wt_add_harm_asm)
SYM(awa_wt_add_harm_asm):
    test    esi, esi
    jle     .Lwt_done
    movss   xmm0, [rdx]         // amp
    movss   xmm1, [rdx + 4]     // cr
    movss   xmm2, [rdx + 8]     // sr
    movss   xmm3, [rdx + 12]    // cw
    movss   xmm4, [rdx + 16]    // sw
.Lwt_loop:
    movss   xmm5, xmm0
    mulss   xmm5, xmm1
    addss   xmm5, [rdi]
    movss   [rdi], xmm5
    movss   xmm6, xmm1
    mulss   xmm6, xmm3
    movss   xmm7, xmm2
    mulss   xmm7, xmm4
    subss   xmm6, xmm7          // ncr = cr*cw - sr*sw
    mulss   xmm1, xmm4
    mulss   xmm2, xmm3
    addss   xmm2, xmm1          // sr  = cr*sw + sr*cw
    movaps  xmm1, xmm6
    add     rdi, 4
    dec     esi
    jnz     .Lwt_loop
.Lwt_done:
    ret

// =============================================================================
// void awa_rms_norm_asm(float* x, int T, int D)
//   rdi=x, esi=T, edx=D
// =============================================================================
.globl SYM(awa_rms_norm_asm)
SYM(awa_rms_norm_asm):
    test    esi, esi
    jle     .Lrn_done
    cvtsi2ss xmm6, edx
    movss   xmm7, [rip + .Lx86_one]
    divss   xmm7, xmm6          // invD
    movss   xmm5, [rip + .Lx86_eps]
    movss   xmm6, [rip + .Lx86_one]
    mov     eax, edx
    shl     rax, 2              // D * 4
.Lrn_t:
    mov     rcx, rdi
    mov     r8d, edx
    xorps   xmm0, xmm0
.Lrn_sum4:
    cmp     r8d, 4
    jl      .Lrn_hsum
    movups  xmm1, [rcx]
    mulps   xmm1, xmm1
    addps   xmm0, xmm1
    add     rcx, 16
    sub     r8d, 4
    jmp     .Lrn_sum4
.Lrn_hsum:
    movhlps xmm1, xmm0
    addps   xmm0, xmm1
    movaps  xmm1, xmm0
    shufps  xmm1, xmm1, 1
    addss   xmm0, xmm1
    test    r8d, r8d
    jz      .Lrn_inv
.Lrn_sum1:
    movss   xmm1, [rcx]
    mulss   xmm1, xmm1
    addss   xmm0, xmm1
    add     rcx, 4
    dec     r8d
    jnz     .Lrn_sum1
.Lrn_inv:
    mulss   xmm0, xmm7
    addss   xmm0, xmm5
    sqrtss  xmm0, xmm0
    movaps  xmm1, xmm6
    divss   xmm1, xmm0          // inv
    shufps  xmm1, xmm1, 0       // broadcast
    mov     rcx, rdi
    mov     r8d, edx
.Lrn_mul4:
    cmp     r8d, 4
    jl      .Lrn_mul1_chk
    movups  xmm2, [rcx]
    mulps   xmm2, xmm1
    movups  [rcx], xmm2
    add     rcx, 16
    sub     r8d, 4
    jmp     .Lrn_mul4
.Lrn_mul1_chk:
    test    r8d, r8d
    jz      .Lrn_next
.Lrn_mul1:
    movss   xmm2, [rcx]
    mulss   xmm2, xmm1
    movss   [rcx], xmm2
    add     rcx, 4
    dec     r8d
    jnz     .Lrn_mul1
.Lrn_next:
    add     rdi, rax
    dec     esi
    jnz     .Lrn_t
.Lrn_done:
    ret

// =============================================================================
// void awa_cfft_stage_asm(float* re, float* im, const float* wr_s, const float* wi_s,
//                         int M, int half)
//   rdi=re, rsi=im, rdx=wr_s, rcx=wi_s, r8d=M, r9d=half
// =============================================================================
.globl SYM(awa_cfft_stage_asm)
SYM(awa_cfft_stage_asm):
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r10d, r9d
    shl     r10d, 1             // len = half << 1
    mov     r11d, r9d
    shl     r11, 2              // half * 4
    xor     eax, eax            // i = 0
.Lfft_i:
    cmp     eax, r8d
    jge     .Lfft_done
    mov     rbx, rax
    shl     rbx, 2
    lea     r12, [rdi + rbx]    // ru
    lea     r13, [rsi + rbx]    // iu
    lea     r14, [r12 + r11]    // rv
    lea     r15, [r13 + r11]    // iv
    xor     ebx, ebx            // j_bytes = 0
.Lfft_j:
    movups  xmm0, [rdx + rbx]   // wr
    movups  xmm1, [rcx + rbx]   // wi
    movups  xmm2, [r14 + rbx]   // vr
    movups  xmm3, [r15 + rbx]   // vi
    movaps  xmm4, xmm2
    mulps   xmm4, xmm0
    movaps  xmm5, xmm3
    mulps   xmm5, xmm1
    subps   xmm4, xmm5          // tr
    mulps   xmm2, xmm1
    mulps   xmm3, xmm0
    addps   xmm2, xmm3          // ti
    movups  xmm6, [r12 + rbx]   // ur
    movups  xmm7, [r13 + rbx]   // ui
    movaps  xmm8, xmm6
    subps   xmm8, xmm4
    movaps  xmm9, xmm7
    subps   xmm9, xmm2
    addps   xmm6, xmm4
    addps   xmm7, xmm2
    movups  [r14 + rbx], xmm8
    movups  [r15 + rbx], xmm9
    movups  [r12 + rbx], xmm6
    movups  [r13 + rbx], xmm7
    add     rbx, 16
    cmp     rbx, r11
    jl      .Lfft_j
    add     eax, r10d
    jmp     .Lfft_i
.Lfft_done:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

// =============================================================================
// void awa_run_stack_d12_asm(const AwaD12Args* args)
//   Register-resident D=12 (252B A26): ct[0..11] in xmm4..xmm6, ht[0..11] in xmm7..xmm9!
//   64-bit offsets: 0=h, 8=r_buf, 16=gb, 24=dw_T, 32=w1_T, 40=w2,
//                   48=T, 52=H_act, 56=ksz, 60=loop_off, 64=loops, 68=n_loops
// =============================================================================
.globl SYM(awa_run_stack_d12_asm)
SYM(awa_run_stack_d12_asm):
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 40             // [0]=l, [4]=dil, [8]=l_mod3, [16]=args (16B aligned after 6 pushes + 40!)

    mov     [rsp + 16], rdi
    mov     r12, [rdi + 0]      // h
    mov     r13, [rdi + 8]      // r_buf
    mov     r14d, [rdi + 48]    // T
    mov     dword ptr [rsp], 0
    mov     dword ptr [rsp + 8], 0

.Ld12_loop:
    mov     rdi, [rsp + 16]
    mov     eax, [rsp]          // l
    cmp     eax, [rdi + 64]     // loops
    jge     .Ld12_done

    mov     ecx, [rsp + 8]      // l % 3
    mov     edx, 1
    shl     edx, cl
    mov     [rsp + 4], edx      // dil

    add     eax, [rdi + 60]     // loop_off + l
    imul    ecx, eax, 48
    mov     rsi, [rdi + 16]     // gb
    lea     r8, [rsi + rcx]     // g_ptr
    add     eax, [rdi + 68]     // + n_loops
    imul    ecx, eax, 48
    lea     r9, [rsi + rcx]     // b_ptr

    movaps  xmm15, [rip + .Lx86_one]
    movups  xmm10, [r8]
    movups  xmm11, [r8 + 16]
    movups  xmm12, [r8 + 32]
    addps   xmm10, xmm15        // g1[0..3]
    addps   xmm11, xmm15        // g1[4..7]
    addps   xmm12, xmm15        // g1[8..11]
    movups  xmm13, [r9]         // b[0..3]
    movups  xmm14, [r9 + 16]    // b[4..7]
    movups  xmm15, [r9 + 32]    // b[8..11]

    // Pass 1: RMSNorm + FiLM
    mov     r8, r12             // ht
    mov     r9, r13             // rt
    mov     ecx, r14d           // cnt = T
.Ld12_norm:
    movups  xmm0, [r8]
    movups  xmm1, [r8 + 16]
    movups  xmm2, [r8 + 32]
    movaps  xmm3, xmm0
    mulps   xmm3, xmm0
    movaps  xmm4, xmm1
    mulps   xmm4, xmm1
    addps   xmm3, xmm4
    movaps  xmm4, xmm2
    mulps   xmm4, xmm2
    addps   xmm3, xmm4
    movhlps xmm4, xmm3
    addps   xmm3, xmm4
    movaps  xmm4, xmm3
    shufps  xmm4, xmm4, 1
    addss   xmm3, xmm4
    mulss   xmm3, [rip + .Lx86_inv12]
    addss   xmm3, [rip + .Lx86_eps]
    sqrtss  xmm3, xmm3
    movss   xmm4, [rip + .Lx86_one]
    divss   xmm4, xmm3
    shufps  xmm4, xmm4, 0       // inv broadcast
    mulps   xmm0, xmm4
    mulps   xmm1, xmm4
    mulps   xmm2, xmm4
    mulps   xmm0, xmm10
    mulps   xmm1, xmm11
    mulps   xmm2, xmm12
    addps   xmm0, xmm13
    addps   xmm1, xmm14
    addps   xmm2, xmm15
    movups  [r9], xmm0
    movups  [r9 + 16], xmm1
    movups  [r9 + 32], xmm2
    add     r8, 48
    add     r9, 48
    dec     ecx
    jnz     .Ld12_norm

    // Pass 2: Register-resident DWConv + ReLU-skip FFN
    mov     rdi, [rsp + 16]
    mov     r8, r12             // ht = h
    mov     r9, [rdi + 24]      // dw_T
    mov     r10, [rdi + 32]     // w1_T
    mov     r11, [rdi + 40]     // w2
    mov     r15d, [rdi + 56]    // ksz
    mov     ebp, r15d
    shr     ebp, 1              // hk
    xor     ebx, ebx            // t = 0
    xorps   xmm15, xmm15        // 0.0f
.Ld12_t:
    cmp     ebx, r14d
    jge     .Ld12_next_l

    xorps   xmm4, xmm4
    xorps   xmm5, xmm5
    xorps   xmm6, xmm6

    xor     ecx, ecx            // j = 0
    mov     rsi, r9             // dwj
.Ld12_dw:
    mov     eax, ecx
    sub     eax, ebp            // j - hk
    imul    eax, [rsp + 4]      // * dil
    add     eax, ebx            // s
    cmp     eax, r14d
    jae     .Ld12_dw_skip
    imul    rdx, rax, 48
    lea     rdx, [r13 + rdx]    // rs
    movups  xmm0, [rdx]
    movups  xmm1, [rdx + 16]
    movups  xmm2, [rdx + 32]
    movups  xmm3, [rsi]
    mulps   xmm0, xmm3
    addps   xmm4, xmm0
    movups  xmm3, [rsi + 16]
    mulps   xmm1, xmm3
    addps   xmm5, xmm1
    movups  xmm3, [rsi + 32]
    mulps   xmm2, xmm3
    addps   xmm6, xmm2
.Ld12_dw_skip:
    add     rsi, 48
    inc     ecx
    cmp     ecx, r15d
    jl      .Ld12_dw

    mov     ecx, [rdi + 52]     // H_act
    test    ecx, ecx
    jz      .Ld12_ffn_done
    movups  xmm7, [r8]
    movups  xmm8, [r8 + 16]
    movups  xmm9, [r8 + 32]
    mov     rsi, r10            // w1j
    mov     rdx, r11            // w2j
.Ld12_ffn:
    movups  xmm0, [rsi]
    movups  xmm1, [rsi + 16]
    movups  xmm2, [rsi + 32]
    mulps   xmm0, xmm4
    mulps   xmm1, xmm5
    mulps   xmm2, xmm6
    addps   xmm0, xmm1
    addps   xmm0, xmm2
    movhlps xmm1, xmm0
    addps   xmm0, xmm1
    movaps  xmm1, xmm0
    shufps  xmm1, xmm1, 1
    addss   xmm0, xmm1
    ucomiss xmm0, xmm15
    jbe     .Ld12_ffn_skip
    shufps  xmm0, xmm0, 0       // broadcast acc
    movups  xmm1, [rdx]
    movups  xmm2, [rdx + 16]
    movups  xmm3, [rdx + 32]
    mulps   xmm1, xmm0
    mulps   xmm2, xmm0
    mulps   xmm3, xmm0
    addps   xmm7, xmm1
    addps   xmm8, xmm2
    addps   xmm9, xmm3
.Ld12_ffn_skip:
    add     rsi, 48
    add     rdx, 48
    dec     ecx
    jnz     .Ld12_ffn
    movups  [r8], xmm7
    movups  [r8 + 16], xmm8
    movups  [r8 + 32], xmm9
.Ld12_ffn_done:
    add     r8, 48
    inc     ebx
    jmp     .Ld12_t

.Ld12_next_l:
    inc     dword ptr [rsp]
    mov     eax, [rsp + 8]
    inc     eax
    cmp     eax, 3
    jne     .Ld12_m3_ok
    xor     eax, eax
.Ld12_m3_ok:
    mov     [rsp + 8], eax
    jmp     .Ld12_loop

.Ld12_done:
    mov     rdi, r12
    mov     esi, r14d
    mov     edx, 12
    call    SYM(awa_rms_norm_asm)

    add     rsp, 40
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
