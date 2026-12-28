# awa-tts 🌾

**米粒（`kome-tts` 15.8 KB）より小さな「粟粒」サイズの日本語音声合成**

- **音声モデル：`2,016 B (1.97 KB)`（高音質）＆ `754 B (0.74 KB)`（極小）** — `chibi-tts` (3.1 MB) から **最大 99.98% 削減（約 4,100 分の 1）**
- **スタンドアローン漢字 G2P モデル：わずか `5,619 B (5.49 KB)`** — 漢字混じり日本語 → 読み＋アクセントを外部辞書なしで変換
- **全 AI モデル合計：`6,373 B (6.22 KB)`（754 B 音声時）〜 `7,635 B (7.46 KB)`（2 KB 音声時）**
- **超軽量ゼロ依存ランタイム** — Freestanding C++20 WebAssembly **50.7 KB**（gzip **21.8 KB**）／ネイティブバイナリ **83.6 KB**、100% オフライン動作

---

## サイズ一覧

### モデル比較

| モデル | サイズ | 備考 |
|---|---:|---|
| `chibi-tts` | 3,100 KB | ベースライン（3.1 MB） |
| `kome-min` | 15.8 KB | 派生元インスピレーション |
| **`models/awa-voice-2kb.k2fn`** | **2,016 B (1.97 KB)** | 推奨 2 KB 音声モデル（分離 Enc/Dec・16係数声門位相・`sat15=0`） |
| **`models/awa-voice-754b.a5v2`** | **754 B (0.74 KB)** | 極小サブ 1 KB 音声モデル（0 B 物理ホルマント事前分布・2 グループ算術符号化・`sat15=0`） |
| `models/awa-voice-2kb-s1.k2fn` | 2,033 B (1.99 KB) | 共有 ConvNeXt 版 2 KB 音声モデル |
| **`models/awa-g2p-5kb.ag2u`** | **5,619 B (5.49 KB)** | 最小スタンドアローン漢字 G2P＋アクセント（1,050 字・未知文 90.65%） |
| `models/awa-g2p.ag2u` | 6,377 B (6.23 KB) | バランス版漢字 G2P＋アクセント（1,200 字・未知文 92.00%） |

### 推論エンジン

| ランタイム | 音声エンジン | 漢字 G2P エンジン | エンジン合計 | モデル込み合計 |
|---|---:|---:|---:|---:|
| **WebAssembly**（生） | 34.2 KB (`35,053 B`) | 16.5 KB (`16,907 B`) | **50.7 KB** | **57.0 KB** (754 B) / **58.2 KB** (2 KB) |
| **WebAssembly**（gzip） | 14.1 KB (`14,477 B`) | 7.6 KB (`7,824 B`) | **21.8 KB** | **28.0 KB** (754 B) / **29.3 KB** (2 KB) |
| **Native**（macOS arm64） | 50.2 KB (`51,400 B`) | 33.4 KB (`34,168 B`) | **83.6 KB** | **89.8 KB** (754 B) / **91.0 KB** (2 KB) |

> ブラウザ WASM 実測速度: G2P `0.1–1.1 ms`・TTS `139–212 ms`（**RTF 0.035x**／リアルタイムの約 28 倍速）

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
  - 帯域別 per-channel 量子化スケール＋Rate-Distortion 5-bit スパイク＆スラブ算術符号化
  - Stage-3 Freeze-Mask 学習（`λ=0`・学習可能スケール・反飽和 `sat15=0`）＋線形パワー帯域バランス損失＋16 係数大音量声門位相分散
- **漢字 G2P モデル（5,619 B / `AG2U`）**:
  - 4 階層前方圧縮（Front-Coding）読みプール＋0 バイト音訓形態則
  - 2 候補漢字の **Flip-Default（値 0 bit 化）** ＋衝突除去済み 16-bit 文脈キーの Golomb-Rice 差分符号化
  - 0 バイト助詞・丁寧語アクセント規則＋小型 Golomb-Rice アクセント表＋0 バイト英字／ローマ字／略語・小数点読み上げルール
- **推論エンジン（Zero-STL C++20 / Freestanding WASM）**:
  - STL・例外・RTTI を使わない単一ファイル実装（`-fno-exceptions -fno-rtti -nostdlib++`）
  - WASM 版は `-nostdlib`＋最小バンプアロケータ（[src/awa_wasm_shim.h](src/awa_wasm_shim.h)）のみで動作し、libc オーバーヘッドを排除

---

## デモ動画

- [demo/awa_tts_demo.mp4](demo/awa_tts_demo.mp4): `awa-voice-2kb.k2fn` (2.0 KB) + `awa-g2p-5kb.ag2u` (5.5 KB) の紹介動画（1080p 60fps）
- [demo/awa_tts_compare_2kb_vs_754b.mp4](demo/awa_tts_compare_2kb_vs_754b.mp4): **`2.0 KB (2,016 B)` vs `754 B` の同一セリフ聴き比べ比較動画**（1080p 60fps）

---

## クレジット・ライセンス

[kome-tts](https://github.com/satoru-net/kome-tts/) および [chibi-tts](https://github.com/shunmori/chibi-tts) にインスパイアされたプロジェクトです。  
[Apache License 2.0](LICENSE) のもとで公開しています。
