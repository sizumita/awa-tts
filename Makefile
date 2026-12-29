CXX ?= clang++
UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)

ifeq ($(UNAME_S),Darwin)
  COLD_FLAGS = -std=c++20 -Oz -fno-exceptions -fno-rtti
  HOT_FLAGS  = -std=c++20 -O2 -fno-unroll-loops -fno-vectorize -fno-slp-vectorize -fno-exceptions -fno-rtti -fno-math-errno -fno-trapping-math -ffp-contract=fast
  LINK_FLAGS = -nostdlib++ -Wl,-dead_strip -Wl,-S
  STRIP_CMD  = strip -x
  LDFLAGS_MATH =
  CF_FLAGS = -framework CoreFoundation
else
  COLD_FLAGS = -std=c++20 -Oz -fno-exceptions -fno-rtti -ffunction-sections -fdata-sections
  HOT_FLAGS  = -std=c++20 -O2 -fno-unroll-loops -fno-vectorize -fno-slp-vectorize -fno-exceptions -fno-rtti -fno-math-errno -fno-trapping-math -ffp-contract=fast -ffunction-sections -fdata-sections
  LINK_FLAGS = -Wl,--gc-sections -s
  STRIP_CMD  = strip -s
  LDFLAGS_MATH = -lm
  CF_FLAGS =
endif

# Auto-select hand-crafted assembly hot kernels for host CPU (ARM64 NEON or x86-64 SSE2)
# Embedded cross-targets:
#   - ARM Cortex-M4F/M7/M33 : -DAWA_EMBEDDED -DAWA_USE_THUMB2_ASM src/awa_hot_thumb2.S
#   - RISC-V RV32IMFC/RV64  : -DAWA_EMBEDDED -DAWA_USE_RISCV_ASM  src/awa_hot_riscv.S
#   - Xtensa ESP32/ESP32-S3 : -DAWA_EMBEDDED -DAWA_USE_XTENSA_ASM src/awa_hot_xtensa.S
ifeq ($(filter arm64 aarch64,$(UNAME_M)),$(UNAME_M))
  ASM_FLAGS = -DAWA_USE_ARM64_ASM
  ASM_SRC   = src/awa_hot_arm64.S
else ifeq ($(filter x86_64 amd64,$(UNAME_M)),$(UNAME_M))
  ASM_FLAGS = -DAWA_USE_X86_64_ASM
  ASM_SRC   = src/awa_hot_x86_64.S
else
  ASM_FLAGS =
  ASM_SRC   =
endif

.PHONY: all native wasm size clean

all: native

native: awa-tts awa-tts-mcu awa-tts-apu awa-tts-252b awa-tts-252b-mcu awa-g2p awa-g2p-cf awa-g2p-ext awa-g2p-hybrid

# Engine 1 (Tier 3 HQ: 24 kHz Minimum-Phase Real-FFT STFT-OLA — all 4 models + ARM64 NEON ASM)
awa-tts: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h $(ASM_SRC)
	$(CXX) $(COLD_FLAGS) -DAWA_VOCODER_TIER=3 -c src/awa_tts.cpp -o /tmp/awa_t3_cold.o
	$(CXX) $(HOT_FLAGS) $(ASM_FLAGS) -DAWA_VOCODER_TIER=3 -c src/awa_hot.cpp -o /tmp/awa_t3_hot.o
	$(CXX) /tmp/awa_t3_cold.o /tmp/awa_t3_hot.o $(ASM_SRC) $(LINK_FLAGS) $(LDFLAGS_MATH) -o awa-tts && $(STRIP_CMD) awa-tts

# Engine 1 (Tier 2 Zero-FFT MCU/IoT — all 4 models + ARM64 NEON ASM)
awa-tts-mcu: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h $(ASM_SRC)
	$(CXX) $(COLD_FLAGS) -DAWA_VOCODER_TIER=2 -c src/awa_tts.cpp -o /tmp/awa_t2_cold.o
	$(CXX) $(HOT_FLAGS) $(ASM_FLAGS) -DAWA_VOCODER_TIER=2 -c src/awa_hot.cpp -o /tmp/awa_t2_hot.o
	$(CXX) /tmp/awa_t2_cold.o /tmp/awa_t2_hot.o $(ASM_SRC) $(LINK_FLAGS) $(LDFLAGS_MATH) -o awa-tts-mcu && $(STRIP_CMD) awa-tts-mcu

# Engine 1 (Tier 1 Zero-FFT Retro APU Direct — all 4 models + ARM64 NEON ASM)
awa-tts-apu: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h $(ASM_SRC)
	$(CXX) $(COLD_FLAGS) -DAWA_VOCODER_TIER=1 -c src/awa_tts.cpp -o /tmp/awa_t1_cold.o
	$(CXX) $(HOT_FLAGS) $(ASM_FLAGS) -DAWA_VOCODER_TIER=1 -c src/awa_hot.cpp -o /tmp/awa_t1_hot.o
	$(CXX) /tmp/awa_t1_cold.o /tmp/awa_t1_hot.o $(ASM_SRC) $(LINK_FLAGS) $(LDFLAGS_MATH) -o awa-tts-apu && $(STRIP_CMD) awa-tts-apu

# Dedicated Ultra-Tiny 252 B (A26-only) Engine — Tier 3 HQ + Register-Resident D=12 ARM64 NEON ASM!
awa-tts-252b: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h $(ASM_SRC)
	$(CXX) $(COLD_FLAGS) -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=3 -c src/awa_tts.cpp -o /tmp/awa_252_cold.o
	$(CXX) $(HOT_FLAGS) $(ASM_FLAGS) -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=3 -c src/awa_hot.cpp -o /tmp/awa_252_hot.o
	$(CXX) /tmp/awa_252_cold.o /tmp/awa_252_hot.o $(ASM_SRC) $(LINK_FLAGS) $(LDFLAGS_MATH) -o awa-tts-252b && $(STRIP_CMD) awa-tts-252b

# Dedicated Ultra-Tiny 252 B (A26-only) MCU Engine — Tier 2 Zero-FFT (ESP32 / embedded reference!)
awa-tts-252b-mcu: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h $(ASM_SRC)
	$(CXX) $(COLD_FLAGS) -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=2 -c src/awa_tts.cpp -o /tmp/awa_252m_cold.o
	$(CXX) $(HOT_FLAGS) $(ASM_FLAGS) -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=2 -c src/awa_hot.cpp -o /tmp/awa_252m_hot.o
	$(CXX) /tmp/awa_252m_cold.o /tmp/awa_252m_hot.o $(ASM_SRC) $(LINK_FLAGS) $(LDFLAGS_MATH) -o awa-tts-252b-mcu && $(STRIP_CMD) awa-tts-252b-mcu

# Engine 2 (Feature: STANDALONE) — Cross-platform macOS/Linux/Windows (5.5-6.2 KB .ag2u model, ZERO OS deps!)
awa-g2p: src/awa_g2p.cpp
	$(CXX) $(COLD_FLAGS) $(LINK_FLAGS) -DG2P_STANDALONE src/awa_g2p.cpp -o awa-g2p $(LDFLAGS_MATH) && $(STRIP_CMD) awa-g2p

# Engine 2 (Feature: CFSTRING) — macOS/iOS native CFStringTokenizer (0-byte model!)
awa-g2p-cf: src/awa_g2p.cpp
ifeq ($(UNAME_S),Darwin)
	$(CXX) $(COLD_FLAGS) $(LINK_FLAGS) -DG2P_CFSTRING src/awa_g2p.cpp $(CF_FLAGS) -o awa-g2p-cf && $(STRIP_CMD) awa-g2p-cf
else
	@echo "awa-g2p-cf is macOS/iOS only (skipped on $(UNAME_S))"
endif

# Engine 2 (Feature: EXT_CMD) — Linux/POSIX/Windows external command (e.g. mecab -Oyomi, 0-byte model!)
awa-g2p-ext: src/awa_g2p.cpp
	$(CXX) $(COLD_FLAGS) $(LINK_FLAGS) -DG2P_EXT_CMD src/awa_g2p.cpp -o awa-g2p-ext $(LDFLAGS_MATH) && $(STRIP_CMD) awa-g2p-ext

# Engine 2 (Feature: WIN_IME) — Windows native MSIME.Japan IFELanguage (build on Windows with -lole32)
awa-g2p-win: src/awa_g2p.cpp
	$(CXX) -std=c++20 -Oz -fno-exceptions -fno-rtti -s -DG2P_WIN_IME src/awa_g2p.cpp -o awa-g2p-win.exe -lole32

# Engine 2 (Feature: HYBRID) — Standalone .ag2u + Platform-native + External command selectable at runtime
awa-g2p-hybrid: src/awa_g2p.cpp
	$(CXX) $(COLD_FLAGS) $(LINK_FLAGS) -DG2P_HYBRID src/awa_g2p.cpp $(CF_FLAGS) $(LDFLAGS_MATH) -o awa-g2p-hybrid && $(STRIP_CMD) awa-g2p-hybrid

# Freestanding WebAssembly build (ZERO JS imports! -Oz cold + -O3 SIMD128 hot + bulk-memory!)
WASM_CXX ?= clang++
VOCODER_TIER ?= 3
WASM_BASE = --target=wasm32-unknown-unknown -std=c++20 -fno-exceptions -fno-rtti -mbulk-memory -DAWA_WASM
WASM_COLD = $(WASM_BASE) -Oz
WASM_HOT  = $(WASM_BASE) -O2 -msimd128 -fno-unroll-loops -fno-vectorize -fno-slp-vectorize -fno-math-errno -fno-trapping-math -ffp-contract=fast
WASM_LINK = --target=wasm32-unknown-unknown -nostdlib -Wl,--no-entry -Wl,--gc-sections -Wl,--strip-all

wasm: web/awa_tts.wasm web/awa_tts_252b.wasm web/awa_g2p.wasm
	@wc -c web/awa_tts.wasm web/awa_tts_252b.wasm web/awa_g2p.wasm web/models/*

web/awa_tts.wasm: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h src/awa_wasm_shim.h
	$(WASM_CXX) $(WASM_COLD) -DAWA_VOCODER_TIER=$(VOCODER_TIER) -c src/awa_tts.cpp -o /tmp/awa_w_cold.o
	$(WASM_CXX) $(WASM_HOT)  -DAWA_VOCODER_TIER=$(VOCODER_TIER) -c src/awa_hot.cpp -o /tmp/awa_w_hot.o
	$(WASM_CXX) $(WASM_LINK) /tmp/awa_w_cold.o /tmp/awa_w_hot.o -o web/awa_tts.wasm

web/awa_tts_252b.wasm: src/awa_tts.cpp src/awa_hot.cpp src/awa_hot.h src/awa_wasm_shim.h
	$(WASM_CXX) $(WASM_COLD) -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=$(VOCODER_TIER) -c src/awa_tts.cpp -o /tmp/awa_w252_cold.o
	$(WASM_CXX) $(WASM_HOT)  -DAWA_ONLY_A26 -DAWA_VOCODER_TIER=$(VOCODER_TIER) -c src/awa_hot.cpp -o /tmp/awa_w252_hot.o
	$(WASM_CXX) $(WASM_LINK) /tmp/awa_w252_cold.o /tmp/awa_w252_hot.o -o web/awa_tts_252b.wasm

web/awa_g2p.wasm: src/awa_g2p.cpp src/awa_wasm_shim.h
	$(WASM_CXX) $(WASM_COLD) $(WASM_LINK) -DG2P_STANDALONE src/awa_g2p.cpp -o web/awa_g2p.wasm

size: native
	@wc -c awa-tts awa-tts-mcu awa-tts-apu awa-tts-252b awa-tts-252b-mcu awa-g2p models/* 2>/dev/null || true

clean:
	rm -f awa-tts awa-tts-mcu awa-tts-apu awa-tts-252b awa-tts-252b-mcu awa-g2p awa-g2p-cf awa-g2p-ext awa-g2p-hybrid awa-g2p-win.exe
