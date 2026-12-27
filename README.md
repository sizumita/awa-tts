# awa-tts 🌾

**米粒（`kome-tts` 15.8 KB）より小さな「粟粒」サイズの日本語音声合成**

- **音響モデル：わずか `2,016 B (1.97 KB)`**（元の `chibi-tts` 3.1 MB から **99.94% 削減・約 1,570 分の 1**、`kome-min.tts` 15.8 KB の **約 1/8**）
- **スタンドアローン漢字 G2P モデル：わずか `5,619 B (5.49 KB)`**（`mame-yomi` 208 KB の **約 1/38**）
- **漢字混じり日本語 → 24 kHz 音声の全 AI モデル合計：`7,635 B (7.46 KB)`**
- **100% オフライン・ゼロ依存 C++20 / WebAssembly**（GitHub Pages ブラウザデモは WASM 込みでも超軽量）

---

## モデル一覧（生バイナリ実測）

| ファイル | 実サイズ | 内容 |
|---|---:|---|
| `models/awa-voice-2kb.k2fn` | **2,016 B (1.97 KB)** | 推奨 2 KB 音声モデル（分離 Enc/Dec `el=4/dl=8`・16係数声門位相・`sat15=0`） |
| `models/awa-voice-2kb-s1.k2fn` | **2,033 B (1.99 KB)** | 共有 ConvNeXt 版 2 KB 音声モデル |
| `models/awa-g2p-5kb.ag2u` | **5,619 B (5.49 KB)** | 最小スタンドアローン漢字 G2P＋アクセント（1,050 字・未知文 90.65%） |
| `models/awa-g2p.ag2u` | **6,377 B (6.23 KB)** | 推奨バランス漢字 G2P＋アクセント（1,200 字・未知文 92.00%） |

---

## 2 エンジン構成 & ビルド時 Feature フラグ

`awa-tts` は **Engine 1（音声合成 `awa-tts`）** と **Engine 2（漢字 G2P `awa-g2p`）** の 2 エンジン構成です。ひらがな・カタカナは `awa-tts` 単体で直接合成でき、漢字混じり文は `--g2p` で Engine 2 と自動連結します。

| ターゲット | Feature フラグ | 対応 OS | 外部モデル |
|---|---|---|---|
| `make awa-tts` | — | macOS / Linux / Windows | `models/awa-voice-2kb.k2fn` (2.0 KB) |
| `make awa-g2p` | `-DG2P_STANDALONE` | macOS / Linux / Windows / WASM | `models/awa-g2p-5kb.ag2u` (5.5 KB) |
| `make awa-g2p-cf` | `-DG2P_CFSTRING` | macOS / iOS (`CFStringTokenizer`) | **0 B** |
| `make awa-g2p-win` | `-DG2P_WIN_IME` | Windows (`IFELanguage` MSIME) | **0 B** |
| `make awa-g2p-ext` | `-DG2P_EXT_CMD` | Linux / 全 OS (`mecab -Oyomi` 等) | **0 B** |
| `make awa-g2p-hybrid` | `-DG2P_HYBRID` | 実行時引数で切替 | 選択可 |
| `make wasm` | `-DAWA_WASM` | ブラウザ (GitHub Pages) | `web/models/*` |

---

## 使い方

```bash
# ビルド（macOS / Linux）
make native

# 1. ひらがな直接入力（Engine 1 単体・2,016 B のみ）
./awa-tts models/awa-voice-2kb.k2fn "はじめまして。きょうはいいてんきですね。" out.wav

# 2. 漢字入力・完全スタンドアローン 2 エンジン（5,619 B G2P + 2,016 B 音声 = 7.46 KB）
./awa-tts --g2p ./awa-g2p models/awa-g2p-5kb.ag2u models/awa-voice-2kb.k2fn \
  "今日はいい天気ですね。お散歩に出かけませんか？" out.wav

# 3. 漢字入力・macOS CFStringTokenizer（G2P モデル 0 B + 2,016 B 音声）
./awa-tts --g2p ./awa-g2p-cf cf models/awa-voice-2kb.k2fn \
  "朝の駅は人が多くて、改札を出るまでに5分もかかった。" out.wav

# 4. Linux 等で外部 mecab を使う場合
./awa-tts --g2p ./awa-g2p-ext "ext:mecab -Oyomi" models/awa-voice-2kb.k2fn \
  "漢字混じりの文章を読み上げます。" out.wav
```

---

## GitHub Pages ライブデモ（WASM）

`web/` ディレクトリにゼロ依存（Freestanding C++20 `-nostdlib`）WebAssembly エンジンと同梱モデルを配置しており、`.github/workflows/pages.yml` でそのまま GitHub Pages にデプロイできます。

| アセット | サイズ | 内容 |
|---|---:|---|
| `web/awa_tts.wasm` | **25,657 B (25.1 KB)** | 音声合成 + 24 kHz ボコーダ WASM エンジン |
| `web/awa_g2p.wasm` | **11,837 B (11.6 KB)** | 漢字 G2P WASM エンジン |
| `web/models/awa-voice-2kb.k2fn` | **2,016 B (1.97 KB)** | 2 KB 音声モデル |
| `web/models/awa-g2p-5kb.ag2u` | **5,619 B (5.49 KB)** | 5.5 KB 漢字 G2P モデル |
| **初回総ダウンロード合計** | **45,129 B (44.1 KB)** | ブラウザ内実測 **RTF 0.035x**（リアルタイムの約 28 倍速） |

```bash
# ローカルで試す
python3 -m http.server 8080 -d web
# http://localhost:8080 を開く
```

GitHub へ push 後、リポジトリの **Settings → Pages → Source: GitHub Actions** を選択すると自動でライブデモが公開されます。

### 紹介動画（1080p 60fps）

`demo/awa_tts_demo.mp4` に、`awa-voice-2kb.k2fn`（2.0 KB）と `awa-g2p-5kb.ag2u`（5.5 KB）だけで全ナレーションを生成した 20.5 秒のプロモーション動画（1920×1080 60fps H.264/AAC）を同梱しています。レンダラー本体は `demo/make_demo_video.swift` にあります。

---

## 小さくできた技術的ポイント

- **音響モデル（2,016 B）**:
  - 0 バイト調音素性（24次元）＋0 バイト韻律 v2（16次元・読点前母音保持）＋0 バイト Mel-DCT 基底（24v+12n）
  - 帯域別 per-channel 量子化スケール＋Rate-Distortion 5-bit スパイク＆スラブ算術符号化
  - Stage-3 Freeze-Mask（`λ=0`・学習可能スケール・反飽和 `sat15=0`）＋線形パワー帯域バランス損失＋16係数大音量声門位相
- **漢字 G2P モデル（5,619 B）**:
  - 4 階層前方圧縮（Front-Coding）読みプール＋0 バイト音訓形態則
  - 2 候補漢字の **Flip-Default（値 0 bit 化）** ＋衝突除去済み 16-bit キーの Golomb-Rice 差分符号化
  - 0 バイト助詞・丁寧語アクセント規則＋小型 Golomb-Rice アクセント表

## クレジット・ライセンス

[kome-tts](https://github.com/satoru-net/kome-tts/) および [chibi-tts](https://github.com/shunmori/chibi-tts) / mame-tts にインスパイアされた派生プロジェクトです。Apache License 2.0 で公開します。
