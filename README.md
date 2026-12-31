# awa-tts 🌾

**米粒（`kome-tts` 15.8 KB）より小さな「粟粒」サイズの日本語音声合成**

- **音声モデル：`2,016 B (1.97 KB)`（高音質）・`754 B (0.74 KB)`（極小）・`500 B (0.49 KB)`（極限）・`252 B (0.25 KB)`（超極限実験）** — `chibi-tts` (3.1 MB) から **最大 99.992% 削減（約 12,600 分の 1）**
- **スタンドアローン漢字 G2P モデル：わずか `5,619 B (5.49 KB)`** — 漢字混じり日本語 → 読み＋アクセントを外部辞書なしで変換
- **全 AI モデル合計：`5,871 B (5.73 KB)`（252 B 音声時）／`6,119 B (5.98 KB)`（500 B 音声時）／`6,373 B (6.22 KB)`（754 B 音声時）／`7,635 B (7.46 KB)`（2 KB 音声時）**
- **超軽量ゼロ依存ランタイム & マルチ ISA アセンブリ** — JS import ゼロ・SIMD128 WebAssembly **54.3 KB（252 B 専用版 38.4 KB / gzip 16.5 KB）**／組み込み MCU 向け 252 B エンジン **Flash `.text` 21.4 KB・静的 BSS 0 B**（ARM64 NEON / Cortex-M4F・M7・M33 Thumb-2 / RISC-V RV32IMFC・RV64GC / Xtensa ESP32・ESP32-S3 / x86-64 SSE2 の 5 ISA アセンブリ対応）、**ネイティブ 430〜3,620 倍速・ブラウザ 250〜295 倍速**
- **ビルド時ボコーダ音質スケーリング** — 同じ `2 KB` / `754 B` / `500 B` / `252 B` モデルのまま、**Tier 3（24 kHz Real-FFT 最高音質）**・**Tier 2（ゼロ FFT MCU 向け）**・**Tier 1（ゼロ FFT レトロ APU 直結）** をビルド時フラグで切替可能

---

## サイズ一覧

### モデル比較

| モデル | サイズ | 備考 |
|---|---:|---|
| `chibi-tts` | 3,100 KB | ベースライン（3.1 MB） |
| `kome-min` | 15.8 KB | 派生元インスピレーション |
| **`models/awa-voice-2kb.k2fn`** | **2,016 B (1.97 KB)** | 推奨 2 KB 音声モデル（分離 Enc/Dec・16係数声門位相・`sat15=0`） |
| **`models/awa-voice-754b.a5v2`** | **754 B (0.74 KB)** | 極小サブ 1 KB 音声モデル（0 B 物理ホルマント事前分布・2 グループ算術符号化・`sat15=0`） |
| **`models/awa-voice-500b.a5hf`** | **500 B (0.49 KB)** | 極限 500 B 音声モデル（Tied-Sign Hopfield FFN・0 B 調音結合事前分布・4-bit 差分スケール・`sat15=0`） |
| **`models/awa-voice-252b.a26`** | **252 B (0.25 KB)** | 超極限実験 252 B 音声モデル（4 B 話者物理 VTLN・0 B 固定符号 Hopfield & Bi-EMA・Markov 2-Context CABAC・`sat15=0`） |
| `models/awa-voice-2kb-s1.k2fn` | 2,033 B (1.99 KB) | 共有 ConvNeXt 版 2 KB 音声モデル |
| **`models/awa-g2p-5kb.ag2u`** | **5,619 B (5.49 KB)** | 最小スタンドアローン漢字 G2P＋アクセント（1,050 字・未知文 90.65%） |
| `models/awa-g2p.ag2u` | 6,377 B (6.23 KB) | バランス版漢字 G2P＋アクセント（1,200 字・未知文 92.00%） |

### 推論エンジン（超最適化・マルチ ISA アセンブリ対応）

| ランタイム | 音声エンジン | 漢字 G2P エンジン | エンジン合計 | モデル込み合計 |
|---|---:|---:|---:|---:|
| **WebAssembly 全モデル版**（生 / SIMD128・0 JS import） | 54.3 KB (`55,553 B`) | 16.5 KB (`16,876 B`) | **70.7 KB** | **76.5 KB** (252 B) / **78.2 KB** (2 KB) |
| **WebAssembly 252 B 専用版** (`awa_tts_252b.wasm` 生 / gzip) | **38.4 KB (`39,369 B`)** / **16.5 KB gzip** | 16.5 KB / 7.6 KB gzip | **54.9 KB** / **24.1 KB gzip** | **60.7 KB** / **29.8 KB gzip** |
| **Native ARM64 (`awa-tts` 全モデル / `awa-tts-252b` 専用)** | `.text` **42.3 KB** / **31.0 KB** | 33.4 KB (`34,168 B`) | — | 67 KB Mach-O + 34 KB G2P |
| **組み込み Cortex-M4F/M7/M33 (252 B Tier 2 MCU + Thumb-2 ASM)** | Flash `.text` **21.4 KB**・静的 BSS **0 B** | — | **21.4 KB Flash** | **21.6 KB Flash** (モデル 252 B 込み) |
| **組み込み ESP32-P4 / RV32IMFC (252 B Tier 2 MCU + RISC-V ASM)** | Flash `.text` **24.5 KB**・静的 BSS **0 B** | — | **24.5 KB Flash** | **24.8 KB Flash** (モデル 252 B 込み) |
| **組み込み ESP32-C3/C6 / RV32IMC (252 B Tier 2, FPU なし純 f32)** | Flash `.text` **25.5 KB**＋soft-float ルーチン・静的 BSS **0 B** | — | **25.5 KB Flash**＋soft-float | **25.8 KB Flash**＋soft-float (モデル 252 B 込み) |

> **実測推論速度（Apple Silicon / ARM64 NEON ASM + ブラウザ WASM SIMD128）**:
> - **組み込み Flash の測定条件**: LLVM 20 `-Oz`・`--gc-sections` 後の `.text`＋`.rodata`（`malloc` 系・`memset`／`memcpy` 等のツールチェーン提供ルーチンは含まない）
> - **ネイティブ純推論 (Tier 3 HQ, 7.4–8.0 秒発話)**: `2 KB` **17.1 ms（430 倍速）**・`754 B` **14.9 ms（497 倍速）**・`500 B` **14.2 ms（564 倍速）**・`252 B` **12.8 ms（612 倍速）**
> - **ネイティブ純推論 (252 B 組み込みモード)**: Tier 2 Zero-FFT MCU **4.06 ms（1,930 倍速）**（動的音響パッチ導入前の値。導入後は同一環境比で ASM あり約 30%・ASM なし約 23% 短縮）・Tier 1 Zero-FFT APU **2.16 ms（3,620 倍速）**
> - **ブラウザ WASM (SIMD128・0 JS import)**: `252 B` **11–13 ms（RTF 0.004x／リアルタイム 250〜295 倍速）**・`2 KB` **23 ms（RTF 0.008x／137 倍速）**

### ビルド時ボコーダ音質スケーリング & 252 B 専用／組み込みターゲット（Engine 1）

モデルファイル（`2 KB` / `754 B` / `500 B` / `252 B`）は 1 バイトも変更せず、`-DAWA_VOCODER_TIER=1|2|3`・`-DAWA_ONLY_A26`・`-DAWA_EMBEDDED` で用途別に最適化できます：

| ターゲット | フラグ | ボコーダ方式 | 7.8 秒音声の純推論 (252 B) | 用途 |
|---|---|---|---|---|
| `make awa-tts` / `awa-tts-252b` | `-DAWA_VOCODER_TIER=3` (`-DAWA_ONLY_A26`) | 24 kHz 最小位相 Real-FFT STFT-OLA（75% Hann 厳密正規化・CLT-4 ノイズ・4-wide SIMD/ASM） | **12.8 ms**（612 倍速） | PC / SBC / ブラウザ最高音質 |
| `make awa-tts-mcu` / `awa-tts-252b-mcu` | `-DAWA_VOCODER_TIER=2` (`-DAWA_ONLY_A26`) | **ゼロ FFT** 64-sample 補間ウェーブテーブル（ASM 発振器）＋2 帯域 Biquad LFSR＋**動的音響パッチ**（メルケプストラムがほぼ定常な最大 3 フレームで波形テーブル評価を 1 回に統合） | **4.06 ms**（1,930 倍速・パッチ導入前） | ESP32 / STM32 / RP2350 マイコン |
| `make awa-tts-apu` | `-DAWA_VOCODER_TIER=1` | **ゼロ FFT** 32-sample × 4-bit Wave RAM＋15-bit LFSR（APU 直結） | **2.16 ms**（3,620 倍速） | ゲームボーイ / レトロ APU 互換 |

#### 組み込み・マルチ ISA アセンブリ対応（[src/awa_embedded.h](src/awa_embedded.h)）

制御ロジック（UTF-8・韻律・CABAC 復号）は `-Oz` 純 `float32` C++（`double` / `libm` / `libc++` / `stdio` 一切なし）で最小 Flash 化し、計算の 95% 以上を占めるホットカーネル（`D=12` レジスタ常駐スタック・RMSNorm・ウェーブテーブル発振器・FFT バタフライ・複素乗算・OLA）だけを 5 種類の CPU ISA 向け手書きアセンブリ（各 **1.1〜1.7 KB**）に分離しています：

| CPU アーキテクチャ | アセンブリファイル | フラグ | 主な対象デバイス |
|---|---|---|---|
| **ARM64 (AArch64 NEON)** | [src/awa_hot_arm64.S](src/awa_hot_arm64.S) (`1.5 KB`) | `-DAWA_USE_ARM64_ASM` | Apple Silicon, Raspberry Pi 4/5, Jetson, Cortex-A |
| **ARM Cortex-M4F / M7 / M33 (Thumb-2 + FPv4-SP)** | [src/awa_hot_thumb2.S](src/awa_hot_thumb2.S) (`1.1 KB`) | `-DAWA_USE_THUMB2_ASM` | STM32F4/F7/H7, RP2350 (Pico 2), nRF52/53, Teensy 4 |
| **RISC-V RV32IMFC / RV64GC (F-ext)** | [src/awa_hot_riscv.S](src/awa_hot_riscv.S) (`1.6 KB`) | `-DAWA_USE_RISCV_ASM` | **ESP32-P4**, CH32V307, RP2350 (Hazard3), Milk-V |
| **Xtensa LX6 / LX7 (FPU + `loopnez`)** | [src/awa_hot_xtensa.S](src/awa_hot_xtensa.S) | `-DAWA_USE_XTENSA_ASM` | **ESP32**, **ESP32-S3** (Windowed & Call0 ABI 両対応) |
| **x86-64 (SSE2)** | [src/awa_hot_x86_64.S](src/awa_hot_x86_64.S) (`1.4 KB`) | `-DAWA_USE_X86_64_ASM` | Intel / AMD SBC, Linux / macOS PC |
| **FPU なし MCU（純 float32 C++）** | （不要・`-DAWA_EMBEDDED` のみ） | `-DAWA_EMBEDDED` | **ESP32-C3 / C6** (`rv32imc`), RP2040 (`cortex-m0+`) |

WASM 版も `make wasm` で全モデル版（`web/awa_tts.wasm`）・252 B 専用版（`web/awa_tts_252b.wasm`）・G2P 版（`web/awa_g2p.wasm`）を一括ビルドできます（`VOCODER_TIER=2` も指定可能）。

---

## ライブデモ（WebAssembly）

ブラウザ上でそのまま試せます（100% クライアントサイド・サーバー通信なし）：  
👉 **https://sizumita.github.io/awa-tts/**

ローカルで起動する場合：

```bash
# ローカルでデモを起動
python3 -m http.server 8080 -d web
# http://localhost:8080 をブラウザで開く
```

WASM モジュールを再ビルドする場合（LLVM `clang++` + `wasm-ld` が必要）：

```bash
make wasm
```

---

## ネイティブ CLI のビルドと使い方

`awa-tts` は **Engine 1（音声合成 `awa-tts`）** と **Engine 2（漢字 G2P `awa-g2p`）** の 2 エンジン構成です。ひらがな・カタカナは `awa-tts` 単体で合成でき、漢字混じり文は `--g2p` で Engine 2 と連結します。

```bash
# ビルド（macOS / Linux）
make native

# 1. ひらがな・カタカナ直接入力（Engine 1 単体・2,016 B モデルのみ）
./awa-tts models/awa-voice-2kb.k2fn "はじめまして。きょうはいいてんきですね。" out.wav

# 2. 漢字入力・完全スタンドアローン（5,619 B G2P + 2,016 B 音声 = 7.46 KB）
./awa-tts --g2p ./awa-g2p models/awa-g2p-5kb.ag2u models/awa-voice-2kb.k2fn \
  "おはようございます。今日もいい天気ですね。" out.wav

# 2b. 極小 754 B 音声モデルを使う場合（5,619 B G2P + 754 B 音声 = 6.22 KB）
./awa-tts --g2p ./awa-g2p models/awa-g2p-5kb.ag2u models/awa-voice-754b.a5v2 \
  "おはようございます。今日もいい天気ですね。" out_754b.wav

# 2c. 極限 500 B 音声モデルを使う場合（5,619 B G2P + 500 B 音声 = 5.98 KB）
./awa-tts --g2p ./awa-g2p models/awa-g2p-5kb.ag2u models/awa-voice-500b.a5hf \
  "おはようございます。今日もいい天気ですね。" out_500b.wav

# 2d. 超極限実験 252 B 音声モデルを使う場合（5,619 B G2P + 252 B 音声 = 5.73 KB）
./awa-tts --g2p ./awa-g2p models/awa-g2p-5kb.ag2u models/awa-voice-252b.a26 \
  "おはようございます。今日もいい天気ですね。" out_252b.wav

# 3. 漢字入力・macOS 標準 CFStringTokenizer（G2P モデル 0 B）
./awa-tts --g2p ./awa-g2p-cf cf models/awa-voice-2kb.k2fn \
  "朝の駅は人が多くて、改札を出るまでに5分もかかった。" out.wav

# 4. Linux 等で外部コマンド（例: MeCab）を G2P に使う場合（G2P モデル 0 B）
./awa-tts --g2p ./awa-g2p-ext "ext:mecab -Oyomi" models/awa-voice-2kb.k2fn \
  "漢字混じりの文章を読み上げます。" out.wav
```

### ビルド時 Feature フラグ（Engine 2: `awa-g2p`）

| ターゲット | Feature フラグ | 対応環境 | 外部モデル |
|---|---|---|---|
| `make awa-g2p` | `-DG2P_STANDALONE` | macOS / Linux / Windows / WASM | `models/awa-g2p-5kb.ag2u` (5.5 KB) |
| `make awa-g2p-cf` | `-DG2P_CFSTRING` | macOS / iOS (`CFStringTokenizer`) | **0 B** |
| `make awa-g2p-win` | `-DG2P_WIN_IME` | Windows (`IFELanguage` MSIME) | **0 B** |
| `make awa-g2p-ext` | `-DG2P_EXT_CMD` | Linux / POSIX / Windows (`mecab -Oyomi` 等) | **0 B** |
| `make awa-g2p-hybrid` | `-DG2P_HYBRID` | 実行時引数でバックエンド切替 | 選択可 |

---

## 技術的ポイント

- **音声モデル（2,016 B / `K2FN`）**:
  - 0 バイト調音素性（24 次元）＋0 バイト韻律特徴 v2（16 次元・読点前母音保持）＋0 バイト Mel-DCT 基底（24v + 12n）
  - 分離 Encoder（4 ループ・`D=22, H=28, k=5`）＋Decoder（8 ループ・`D=22, H=48, k=7`）＋共有低ランク FiLM（`gb_u 24×6 @ gb_v 6×22`）
  - 帯域別 per-channel 量子化スケール（158 B）＋Rate-Distortion 5-bit スパイク＆スラブ算術符号化（5,812 パラメータ中 1,996 非ゼロ・ゼロ率 65.7%）
  - Stage-3 Freeze-Mask 学習（`λ=0`・学習可能スケール・反飽和 `sat15=0`）＋線形パワー 5 帯域バランス損失＋16 係数大音量声門位相分散
- **極小音声モデル（754 B / `A5V2`）**:
  - **メタデータ 70 B への極限圧縮（2 KB 版の 313 B から 243 B 削減）**: `mcep_ac`・`f0_lin`・`dur_lin` も算術符号化ストリームへ統合し、DC 成分のみ `mcep_dc`（4 B f16）で分離。声門位相は 12 係数 4-bit 圧縮（8 B）、量子化スケールは `out_v` のみチャネル別（20 B）で他はテンソル単位（17 B）
  - **2 グループ Spike-and-Laplace 算術符号化**: 密な小ヘッド群（Group 0: 580 パラメータ・ゼロ率 38.3% → `275 B`）と疎な大行列群（Group 1: 1,920 パラメータ・ゼロ率 78.7% → `409 B`）で別々の 2 バイト確率モデル `(p0, β)` を最適化し、エントロピー符号化効率を最大化
  - **0 バイト物理ホルマント／摩擦音事前分布 (`prior_h`, `prior_n`)**: 日本語 5 母音の F1/F2/F3・鼻音・摩擦音帯域・無音床を数式で決定論的生成し、ネットワークは話者固有の声色と調音結合の残差のみを学習
  - **低ランク韻律入力 (`pros_u 16×4 @ pros_v 4×16`)＋最適密度共有 ConvNeXt (`D=16, H=28`, 4+8 ループ, `sat15=0`)**: 全 2,500 パラメータ中 767 非ゼロ重み（ゼロ率 69.3%）を高密度に活用
- **極限実験音声モデル（500 B / `A5HF`）**:
  - **Tied-Sign Hopfield FFN (`h += (ReLU(r @ w1) * ffn_s) @ w1^T`)**: FFN 出力行列 `w2` を 0 バイト化し、`w1` の転置と 24 個の符号付きゲイン `ffn_s`（興奮性＋抑制性）を共有。`D=14, H=24` の共有 ConvNeXt を 5-bit 精度のまま **ぴったり 500 バイト** に圧縮（推論時はロード時に `w2` へ畳み込み、ランタイム追加コストゼロ）
  - **メタデータ 60 B 化＋4-bit 差分パック per-channel スケール**: `out_v`（18 チャネル）の対数スケールを基準 1 B＋4-bit 差分 9 B（計 10 B）に圧縮し、層変調も 0 バイト Chebyshev 基底 `L_emb (12×3) @ film_w (3×28)` へ置換
  - **0 バイト調音結合（Coarticulated）物理スペクトル事前分布＋Fujisaki 抑揚・継続長事前分布**: 音素ごとの物理ホルマント分布を 5-tap 指数カーネル `[0.10, 0.22, 0.36, 0.22, 0.10]` で時間平滑化してからニューラル残差を加算。加えて `D=24` 大型 FP32 教師モデルからの出力・中間表現蒸留と NHV 型スペクトル収束＋ホルマント勾配損失で学習
- **超極限実験音声モデル（252 B / `A26`）**:
  - **4 B 話者物理 VTLN ＋ 0 B 音素適応調音バネ事前分布**: わずか 4 bytes（声道長ワープ・1 次傾斜・2 次中域カーブ・ホルマント Q 値）で 0 B 物理ホルマント表を話者声質へ写像し、音素クラス別の 3 段階バネ平滑（母音滑らか・破裂音鋭利）で調音結合を再現（事前分布単体で `-5.05 dB` 改善）
  - **0 B 固定符号 Hopfield FFN & 0 B 固定双方向 EMA `dw` & 0 B 活性順ソート Markov 2-Context CABAC**: ReLU の正の斉次性により `ffn_s` を `[+1]*10, [-1]*10` に完全 0 B 化し、時間混合も 0 B 固定双方向 EMA＋1 次/2 次微分カーネルに置換。残る 224 B の単一ストリームに **Markov 2-Context CABAC (`prev==0` / `prev!=0`)**＋列優先・活性順ソート＋1 B `out_v` 解析的スケール曲線を適用し、全 844 パラメータ中 239 非ゼロ（`D=12, H=20, 14v+6n, sat15=0`）を **252 バイト（メタデータ 28 B＋重み 224 B）** に凝縮
- **漢字 G2P モデル（5,619 B / `AG2U`）**:
  - 4 階層前方圧縮（Front-Coding）読みプール＋0 バイト音訓形態則
  - 2 候補漢字の **Flip-Default（値 0 bit 化）** ＋衝突除去済み 16-bit 文脈キーの Golomb-Rice 差分符号化
  - 0 バイト助詞・丁寧語アクセント規則＋小型 Golomb-Rice アクセント表＋0 バイト英字／ローマ字／略語・小数点読み上げルール
- **推論エンジン（Zero-STL C++20 / Freestanding WASM）**:
  - STL・例外・RTTI を使わない単一ファイル実装（`-fno-exceptions -fno-rtti -nostdlib++`）
  - WASM 版は `-nostdlib`＋最小バンプアロケータ（[src/awa_wasm_shim.h](src/awa_wasm_shim.h)）のみで動作し、libc オーバーヘッドを排除

---

## モデル内部構造（2,016 B / `K2FN`）

推奨モデル [models/awa-voice-2kb.k2fn](models/awa-voice-2kb.k2fn)（`K2FN` `aid=1`, 分離 Enc/Dec `D=22`）の推論フロー全体図です。入力素性・音素因子行列・Mel-DCT 基底はすべて 0 バイトの数式生成で、学習済み重み（5,812 パラメータ）は 5-bit（`-15..+15`）算術符号化ストリームとして `1,703 B` に収まっています。

```mermaid
flowchart TD
    IN["入力: Phoneme ID (0..55) & Pitch Accent (0..3)"]
    ART["0 B 調音素性行列 (56x24 -> 24d)"]
    PROS["0 B 韻律特徴 v2 (16d: アクセント・下がり目・読点保持)"]
    IN --> ART
    IN --> PROS

    CAT["結合 40d -> in_proj (40->22) + RMSNorm"]
    ART --> CAT
    PROS --> CAT

    FILM["共有低ランク FiLM: gb_u (24x6) @ gb_v (6x22) -> 12層分の (g_l, b_l)"]

    subgraph ENC["Encoder (4 ループ, dilation = 1, 2, 4, 1)"]
        E1["RMSNorm -> FiLM (g_l, b_l)"]
        E2["DWConv1d (D=22, k=5) -> Linear (22->28) -> ReLU -> Linear (28->22) + Residual"]
        E1 --> E2
    end
    CAT --> E1
    FILM -.-> E1

    DUR["継続長予測: 0 B 36->56 base_dur + h @ dur_w (22->2) + pros @ dur_lin (16->2) + durb"]
    E2 --> DUR
    PROS --> DUR

    LR["Length Regulator (音素 -> T フレーム展開) + x_pos (4->22) + RMSNorm"]
    E2 --> LR
    DUR --> LR

    subgraph DEC["Decoder (8 ループ・分離重み, dilation = 1, 2, 4, 1, 2, 4, 1, 2)"]
        D1["RMSNorm -> FiLM (g_l, b_l)"]
        D2["DWConv1d (D=22, k=7) -> Linear (22->48) -> ReLU -> Linear (48->22) + Residual"]
        D1 --> D2
    end
    LR --> D1
    FILM -.-> D1

    F0["二段階 Bezier F0: (pros @ f0_lin + h @ f0_h) -> 二次ベジェ -> 非対称指数平滑 (f0_tau) + hd @ f0_d + f0_bias"]
    E2 --> F0
    PROS --> F0
    D2 --> F0

    OUTV["有声ヘッド: hd @ out_v (22->24) * scale_h + mu_h"]
    OUTN["息・ノイズヘッド: hd @ out_n (22->12) * scale_n + mu_n"]
    D2 --> OUTV
    D2 --> OUTN

    DCT["0 B Mel-DCT 基底 (24->257 有声, 12->129 ノイズ) + 16係数 大音量声門位相分散"]
    OUTV --> DCT
    OUTN --> DCT

    VOC["24 kHz ボコーダ (Tier 3 Real-FFT / Tier 2 Zero-FFT Wavetable / Tier 1 APU) -> PCM WAV"]
    F0 --> VOC
    DCT --> VOC
```

### `awa-voice-2kb.k2fn`（2,016 B）バイナリ内訳

| セクション | サイズ | 内容 |
|---|---:|---|
| 固定ヘッダ・8-bit 小ヘッド | `153 B` | Magic/ID (`5 B`), `durb/f0_bias` f16 (`6 B`), `f0_tau` (`2 B`), `mcep_mean[36]` (`38 B`), `glottal_phase[16]` (`18 B`), `f0_lin[16×3]` (`50 B`), `dur_lin[16×2]` (`34 B`) |
| チャネル別対数スケール | `158 B` | `in_proj` / `dw` / `w2` / `out_v` / `out_n` / `dur_w` / `f0_h` 等の int8 対数ステップ（`LOG_STEP=0.038`） |
| 確率モデルヘッダ | `2 B` | Spike-and-Laplace CDF パラメータ `(p0, β)` |
| 算術符号化 5-bit 重み | `1,703 B` | 5,812 パラメータ（非ゼロ 1,996・ゼロ率 65.7%・`sat15=0`、30-bit レンジ符号化） |
| **合計** | **`2,016 B`** | **1.97 KB（厳密 2 KB 以下）** |

---

## 学習・モデル構築（`train/`）

`train/` ディレクトリに、自己完結・汎用化した学習スクリプト一式（`PyTorch` + `NumPy` のみ、外部リポジトリ依存なし）を収録しています。データセット形式やオプションの詳細は [train/README.md](train/README.md) を参照してください。

```bash
# 2,016 B 音声モデル（K2FN）の学習
python3 train/train_voice.py --arch 2kb --cache data/acoustic_cache.pt --out-dir out

# 754 B 音声モデル（A5V2）の学習（512b / 640b も指定可能）
python3 train/train_voice.py --arch 754b --cache data/acoustic_cache.pt --out-dir out

# 500 B 音声モデル（A5HF Tied-Sign Hopfield FFN）の学習
python3 train/train_voice.py --arch 500b --cache data/acoustic_cache.pt --out-dir out

# 252 B 音声モデル（A26 4 B VTLN + Fixed-Sign Hopfield + Markov CABAC）の学習
python3 train/train_voice.py --arch 252b --cache data/acoustic_cache.pt --out-dir out

# スタンドアローン漢字 G2P モデル（AG2U）の構築
python3 train/build_g2p.py --corpus data/corpus_readings.jsonl --dict data/kanji_dict.json --out out/awa-g2p.ag2u
```

---

## デモ動画

- [demo/awa_tts_demo.mp4](demo/awa_tts_demo.mp4): `awa-voice-2kb.k2fn` (2.0 KB) + `awa-g2p-5kb.ag2u` (5.5 KB) の紹介動画（1080p 60fps）
- [demo/awa_tts_compare_2kb_vs_754b.mp4](demo/awa_tts_compare_2kb_vs_754b.mp4): `2.0 KB (2,016 B)` vs `754 B` の同一セリフ聴き比べ比較動画（1080p 60fps）
- [demo/awa_tts_compare_2kb_754b_500b.mp4](demo/awa_tts_compare_2kb_754b_500b.mp4): `2.0 KB (2,016 B)` vs `754 B` vs `500 B` の 3 モデル聴き比べ比較動画（1080p 60fps）
- [demo/awa_tts_compare_2kb_vs_252b.mp4](demo/awa_tts_compare_2kb_vs_252b.mp4): **`2.0 KB (2,016 B)` vs `252 B`（約 1/8・chibi-tts 比 1/12,600）の同一セリフ聴き比べ比較動画**（1080p 60fps）

---

## クレジット・ライセンス

[kome-tts](https://github.com/satoru-net/kome-tts/) および [chibi-tts](https://github.com/shunmori/chibi-tts) にインスパイアされたプロジェクトです。  
[Apache License 2.0](LICENSE) のもとで公開しています。
