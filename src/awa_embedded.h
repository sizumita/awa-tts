// Awa-TTS Freestanding Embedded C/C++ API (ESP32 / ESP32-S3 / ESP32-P4 / STM32 / RP2350 / Bare-Metal)
// Compile with:
//   -DAWA_EMBEDDED -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=2 (Zero-FFT MCU, ~20-26 KB Flash!)
//   + link one arch assembly file (optional):
//     - ARM Cortex-M4F/M7/M33 : -DAWA_USE_THUMB2_ASM src/awa_hot_thumb2.S
//     - RISC-V RV32IMFC/RV64  : -DAWA_USE_RISCV_ASM  src/awa_hot_riscv.S
//     - Xtensa ESP32/ESP32-S3 : -DAWA_USE_XTENSA_ASM src/awa_hot_xtensa.S
//     - ARM64 / RPi / Jetson  : -DAWA_USE_ARM64_ASM  src/awa_hot_arm64.S
//     - x86-64 SBC / PC       : -DAWA_USE_X86_64_ASM src/awa_hot_x86_64.S
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct AwaEngine AwaEngine;

// Allocate an engine handle (returns NULL on OOM).
AwaEngine* awa_engine_create(void);

// Destroy an engine handle and free all loaded weights.
void awa_engine_destroy(AwaEngine* eng);

// Load a voice model from Flash / ROM / RAM (e.g. awa-voice-252b.a26, 252 bytes).
// Returns 1 on success, 0 on failure.
int awa_engine_load(AwaEngine* eng, const uint8_t* model_bytes, int model_len);

// Synthesize UTF-8 hiragana/katakana (with optional ', /, _, punctuation) to 24 kHz float32 PCM [-1, 1].
// Allocates *pcm_out (caller frees via awa_pcm_free). Returns number of samples, or 0 on error.
int awa_engine_synth(const AwaEngine* eng, const char* kana_utf8, float** pcm_out);

// Free PCM buffer returned by awa_engine_synth.
void awa_pcm_free(float* pcm);

#ifdef __cplusplus
}
#endif
