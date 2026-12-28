CXX ?= clang++
ZIG ?= zig
UNAME_S := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
  CXXFLAGS = -std=c++20 -Oz -fno-exceptions -fno-rtti -nostdlib++ -Wl,-dead_strip -Wl,-S
  STRIP_CMD = strip -x
  LDFLAGS_MATH =
  CF_FLAGS = -framework CoreFoundation
else
  CXXFLAGS = -std=c++20 -Oz -fno-exceptions -fno-rtti -ffunction-sections -fdata-sections -Wl,--gc-sections -s
  STRIP_CMD = strip -s
  LDFLAGS_MATH = -lm
  CF_FLAGS =
endif

.PHONY: all native wasm size clean

all: native

native: awa-tts awa-tts-mcu awa-tts-apu awa-g2p awa-g2p-cf awa-g2p-ext awa-g2p-hybrid

# Engine 1 (Tier 3: HQ 24 kHz Minimum-Phase Real-FFT STFT-OLA vocoder — default)
awa-tts: src/awa_tts.cpp
	$(CXX) $(CXXFLAGS) -DAWA_VOCODER_TIER=3 src/awa_tts.cpp -o awa-tts $(LDFLAGS_MATH) && $(STRIP_CMD) awa-tts

# Engine 1 (Tier 2: Zero-FFT MCU/IoT — 64-sample 16-bit Wavetable + Dual-SVF LFSR noise)
awa-tts-mcu: src/awa_tts.cpp
	$(CXX) $(CXXFLAGS) -DAWA_VOCODER_TIER=2 src/awa_tts.cpp -o awa-tts-mcu $(LDFLAGS_MATH) && $(STRIP_CMD) awa-tts-mcu

# Engine 1 (Tier 1: Zero-FFT Retro APU Direct — 32-sample 4-bit Wave RAM + 15-bit LFSR noise)
awa-tts-apu: src/awa_tts.cpp
	$(CXX) $(CXXFLAGS) -DAWA_VOCODER_TIER=1 src/awa_tts.cpp -o awa-tts-apu $(LDFLAGS_MATH) && $(STRIP_CMD) awa-tts-apu

# Engine 2 (Feature: STANDALONE) — Cross-platform macOS/Linux/Windows (5.5-6.2 KB .ag2u model, ZERO OS deps!)
awa-g2p: src/awa_g2p.cpp
	$(CXX) $(CXXFLAGS) -DG2P_STANDALONE src/awa_g2p.cpp -o awa-g2p $(LDFLAGS_MATH) && $(STRIP_CMD) awa-g2p

# Engine 2 (Feature: CFSTRING) — macOS/iOS native CFStringTokenizer (0-byte model!)
awa-g2p-cf: src/awa_g2p.cpp
ifeq ($(UNAME_S),Darwin)
	$(CXX) $(CXXFLAGS) -DG2P_CFSTRING src/awa_g2p.cpp $(CF_FLAGS) -o awa-g2p-cf && $(STRIP_CMD) awa-g2p-cf
else
	@echo "awa-g2p-cf is macOS/iOS only (skipped on $(UNAME_S))"
endif

# Engine 2 (Feature: EXT_CMD) — Linux/POSIX/Windows external command (e.g. mecab -Oyomi, 0-byte model!)
awa-g2p-ext: src/awa_g2p.cpp
	$(CXX) $(CXXFLAGS) -DG2P_EXT_CMD src/awa_g2p.cpp -o awa-g2p-ext $(LDFLAGS_MATH) && $(STRIP_CMD) awa-g2p-ext

# Engine 2 (Feature: WIN_IME) — Windows native MSIME.Japan IFELanguage (build on Windows with -lole32)
awa-g2p-win: src/awa_g2p.cpp
	$(CXX) -std=c++20 -Oz -fno-exceptions -fno-rtti -s -DG2P_WIN_IME src/awa_g2p.cpp -o awa-g2p-win.exe -lole32

# Engine 2 (Feature: HYBRID) — Standalone .ag2u + Platform-native + External command selectable at runtime
awa-g2p-hybrid: src/awa_g2p.cpp
	$(CXX) $(CXXFLAGS) -DG2P_HYBRID src/awa_g2p.cpp $(CF_FLAGS) $(LDFLAGS_MATH) -o awa-g2p-hybrid && $(STRIP_CMD) awa-g2p-hybrid

# Freestanding WebAssembly build for GitHub Pages live demo (override VOCODER_TIER=1|2|3)
WASM_CXX ?= clang++
VOCODER_TIER ?= 3
WASM_FLAGS = --target=wasm32-unknown-unknown -std=c++20 -Oz -fno-exceptions -fno-rtti -nostdlib -Wl,--no-entry -Wl,--allow-undefined -Wl,--strip-all -DAWA_WASM

wasm: web/awa_tts.wasm web/awa_g2p.wasm
	@wc -c web/awa_tts.wasm web/awa_g2p.wasm web/models/*

web/awa_tts.wasm: src/awa_tts.cpp src/awa_wasm_shim.h
	$(WASM_CXX) $(WASM_FLAGS) -DAWA_VOCODER_TIER=$(VOCODER_TIER) src/awa_tts.cpp -o web/awa_tts.wasm

web/awa_g2p.wasm: src/awa_g2p.cpp src/awa_wasm_shim.h
	$(WASM_CXX) $(WASM_FLAGS) -DG2P_STANDALONE src/awa_g2p.cpp -o web/awa_g2p.wasm

size: native
	@wc -c awa-tts awa-tts-mcu awa-tts-apu awa-g2p awa-g2p-cf awa-g2p-ext awa-g2p-hybrid models/* 2>/dev/null || true

clean:
	rm -f awa-tts awa-tts-mcu awa-tts-apu awa-g2p awa-g2p-cf awa-g2p-ext awa-g2p-hybrid awa-g2p-win.exe
