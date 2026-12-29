# awa-tts Training Scripts (`train/`)

`awa-tts` の音声モデル（`K2FN` 1.5–2.0 KB / `A5V2` 512–768 B / `A5HF` 500 B / `A26` 252 B）およびスタンドアローン漢字 G2P モデル（`AG2U` 5.5–6.3 KB）を学習・ビルドするための汎用・自己完結スクリプト群です。  
出力バイナリはそのまま `./awa-tts`・`./awa-g2p`・`web/awa_tts.wasm`・`web/awa_g2p.wasm` で動作します。

## 構成

| ファイル | 役割 | 依存ライブラリ |
|---|---|---|
| `common.py` | 0 B 調音素性・韻律 v2・Mel-DCT 基底・0 B 物理ホルマント事前分布・30-bit 算術符号器・反飽和 5-bit RD 量子化・知覚損失・24 kHz ボコーダ | `torch`, `numpy` |
| `train_voice.py` | 音声モデル学習（`K2FN` / `A5V2` 両対応・3 段階 FP32 → RD 圧縮 → Freeze-Mask 学習） | `torch`, `numpy` |
| `build_g2p.py` | スタンドアローン漢字 G2P＋アクセントモデル（`AG2U`）の構築・検証 | `numpy` |

## 1. 音声モデルの学習（`train_voice.py`）

### 対応プリセット（`--arch`）

| `--arch` | 形式 | バイト上限 | アーキテクチャ概要 |
|---|---|---:|---|
| `2kb` | `K2FN` | `2,048 B` | 分離 Enc(`D=22, H=28, L=4`) + Dec(`D=22, H=48, L=8`), Mel-DCT `24v+12n`（推奨・`awa-voice-2kb.k2fn` 相当） |
| `2kb_shared` | `K2FN` | `2,048 B` | 共有 ConvNeXt(`D=24, H=52, L=4+8`), Mel-DCT `24v+12n` |
| `15kb` | `K2FN` | `1,536 B` | 共有 ConvNeXt(`D=22, H=42, L=4+8`), Mel-DCT `22v+12n` |
| `754b` | `A5V2` | `768 B` | 共有 ConvNeXt(`D=16, H=28, L=4+8`), 0 B 物理事前分布, 2 グループ CDF, Mel-DCT `20v+12n`（`awa-voice-754b.a5v2` 相当） |
| `640b` | `A5V2` | `640 B` | 共有 ConvNeXt(`D=14, H=24, L=4+8`), Mel-DCT `20v+10n` |
| `512b` | `A5V2` | `512 B` | 共有 ConvNeXt(`D=12, H=20, L=4+8`), Mel-DCT `18v+10n` |
| `500b` | `A5HF` | `512 B` | Tied-Sign Hopfield FFN(`D=14, H=24, L=4+8`), 0 B 調音結合事前分布, 4-bit 差分スケール（`awa-voice-500b.a5hf` 相当） |
| `500b_untied` | `A5HF` | `512 B` | 最適密度 5-bit ConvNeXt(`D=12, H=16, L=4+8`), 0 B 調音結合事前分布 |
| `252b` | `A26` | `256 B` | 0 B 固定符号 Hopfield(`D=12, H=20, L=4+8`), 4 B VTLN + 0 B Bi-EMA + Markov CABAC, Mel-DCT `14v+6n`（`awa-voice-252b.a26` 相当） |

### 入力キャッシュ（`.pt`）のフォーマット

`torch.save(dict, "data/acoustic_cache.pt")` で以下のキーを格納した辞書を用意します（フレームシフト 256 samples @ 24 kHz）：

| キー | 型・形状 | 内容 |
|---|---|---|
| `ids` | `int64` / `int16` `[N_phon]` | 音素 ID（0..55, layout `ja-l1-1`；`common.SYMBOLS` 参照） |
| `pit` | `int64` / `int8` `[N_phon]` | ピッチアクセント記号（`0`=無, `1`=低, `2`=高, `3`=下がり目） |
| `d` | `int64` / `int16` `[N_phon]` | 各音素のフレーム長 |
| `raw` | `float32` / `f16` `[N_phon, 2]` | `[log1p(d), is_active_logit]` 継続長ターゲット |
| `p_off` | `int64` `[N_utt + 1]` | 発話ごとの音素開始オフセット |
| `f_off` | `int64` `[N_utt + 1]` | 発話ごとのフレーム開始オフセット |
| `f0` | `float32` / `f16` `[N_frame]` | `log(F0_Hz / 200.0)` |
| `sh` | `float32` / `f16` `[N_frame, 64]` | 有声 Mel-64 対数振幅スペクトル（0..12 kHz） |
| `sn` | `float32` / `f16` `[N_frame, 32]` | ノイズ／息 Mel-32 対数振幅スペクトル（0..12 kHz） |

### 実行例

```bash
# 2,016 B 級（K2FN 分離 Enc/Dec）を学習
python3 train/train_voice.py \
  --arch 2kb \
  --cache data/acoustic_cache.pt \
  --steps 30000 \
  --out-dir out

# 754 B 級（A5V2 サブ 1 KB）を学習
python3 train/train_voice.py \
  --arch 754b \
  --cache data/acoustic_cache.pt \
  --steps 26000 \
  --out-dir out

# 500 B 級（A5HF Tied-Sign Hopfield FFN）を学習
python3 train/train_voice.py \
  --arch 500b \
  --cache data/acoustic_cache.pt \
  --steps 30000 \
  --out-dir out

# 252 B 級（A26 4 B VTLN + Markov CABAC）を学習
python3 train/train_voice.py \
  --arch 252b \
  --cache data/acoustic_cache.pt \
  --steps 35000 \
  --out-dir out

# 既存バイナリの構造検査＆ビット完全一致ラウンドトリップ検証
python3 train/train_voice.py --verify-bin models/awa-voice-2kb.k2fn
python3 train/train_voice.py --verify-bin models/awa-voice-754b.a5v2
python3 train/train_voice.py --verify-bin models/awa-voice-500b.a5hf
python3 train/train_voice.py --verify-bin models/awa-voice-252b.a26
```

> 話者固有の声門位相分散（16 係数または 12 係数）を使いたい場合は `--glottal-phase phase.npy` で指定できます（省略時はウォームなデフォルト声門位相を使用）。

## 2. 漢字 G2P モデルの構築（`build_g2p.py`）

### 入力フォーマット

- `--corpus`: 1 行 1 JSON の JSONL ファイル（例：`{"text": "今日はいい天気ですね。", "reading": "キョ'ーワ/イ'イ/テ'ンキデスネ"}`）
- `--dict`: 漢字→読み候補リストの JSON ファイル（例：`{"漢": ["カン"], "字": ["ジ", "アザ"]}`）または `mame-yomi.bin`

### 実行例

```bash
# ~5.5 KB モデル（1,050 字）をビルド
python3 train/build_g2p.py \
  --corpus data/corpus_readings.jsonl \
  --dict data/kanji_dict.json \
  --max-kanji 1050 --max-ov2 700 --max-ov3 450 --max-ac 140 \
  --out out/awa-g2p-5kb.ag2u

# ~6.2 KB モデル（1,200 字）をビルド
python3 train/build_g2p.py \
  --corpus data/corpus_readings.jsonl \
  --dict data/kanji_dict.json \
  --max-kanji 1200 --min-alt-share 0.12 --max-ov2 950 --max-ov3 550 --max-ac 180 \
  --out out/awa-g2p.ag2u

# 既存バイナリの検証＋推論テスト
python3 train/build_g2p.py --verify models/awa-g2p-5kb.ag2u
```
