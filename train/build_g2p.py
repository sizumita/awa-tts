#!/usr/bin/env python3
"""Standalone Kanji G2P + Accent model builder for awa-tts (AG2U binary format).

Completely self-contained (NumPy + Python stdlib only). Builds ultra-compact (~5.0 - 6.5 KB)
standalone Japanese Kanji G2P binaries directly compatible with `./awa-g2p` and `web/awa_g2p.wasm`:
  1. 4-Tier Lexicographically Front-Coded Katakana Reading Pool (30-bit arithmetic coded)
  2. Golomb-Rice delta-coded sorted Kanji codepoints + 16-bit SplitMix context override keys
  3. Zero-bit Flip-Default values for 2-candidate kanji (0 bits stored per override!)
  4. Zero-byte Japanese case-particle / polite-auxiliary accent rules + Golomb-Rice accent table

Inputs:
  --corpus <jsonl>  : JSONL file where each line has {"text": "...", "reading": "..."}
                      (`reading` uses katakana + '/' phrase breaks + '_' pauses + "'" accent drops)
  --dict   <path>   : Kanji reading candidate dictionary as JSON (`{"漢": ["カン"], ...}`)
                      or binary `mame-yomi.bin` format.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import struct
from collections import Counter, defaultdict
from typing import Dict, List, Optional, Tuple

import numpy as np


# 92 Katakana symbols: 0 = string terminator, 1..90 = U+30A1..U+30FA, 91 = 'ー'
KANA_LIST = [""] + [chr(c) for c in range(0x30A1, 0x30FB)] + ["ー"]
KANA2ID = {c: i for i, c in enumerate(KANA_LIST)}
N_KANA = len(KANA_LIST)  # 92
CDF_TOT = 16384

# 0-byte built-in jukujikun & kanji numerals (must stay synced with src/awa_g2p.cpp)
JUKUJIKUN = {
    "今日": "キョー", "明日": "アシタ", "昨日": "キノー", "今年": "コトシ",
    "日本": "ニホン", "大人": "オトナ", "一人": "ヒトリ", "二人": "フタリ",
    "友達": "トモダチ", "時計": "トケー", "眼鏡": "メガネ", "上手": "ジョーズ",
    "下手": "ヘタ", "二十歳": "ハタチ", "今朝": "ケサ", "田舎": "イナカ",
    "土産": "ミヤゲ", "部屋": "ヘヤ", "笑顔": "エガオ", "紅葉": "モミジ",
    "梅雨": "ツユ", "相撲": "スモー", "浴衣": "ユカタ", "素敵": "ステキ",
    "綺麗": "キレー", "可愛い": "カワイー", "面白い": "オモシロイ", "大丈夫": "ダイジョーブ",
    "以下": "イカ", "以上": "イジョー", "以外": "イガイ", "以内": "イナイ",
    "音声": "オンセー", "合成": "ゴーセー", "場合": "バアイ", "大声": "オーゴエ",
    "二日": "フツカ", "三日": "ミッカ", "四日": "ヨッカ", "五日": "イツカ",
    "六日": "ムイカ", "七日": "ナノカ", "八日": "ヨーカ", "九日": "ココノカ",
    "十日": "トーカ", "二十日": "ハツカ",
}
NUM_DEFAULT = {
    "〇": "ゼロ", "零": "レー", "一": "イチ", "二": "ニ", "三": "サン", "四": "ヨン",
    "五": "ゴ", "六": "ロク", "七": "ナナ", "八": "ハチ", "九": "キュー",
    "十": "ジュー", "百": "ヒャク", "千": "セン", "万": "マン", "億": "オク",
}


# ---------------------------------------------------------------------------
# Character utilities & deterministic 16-bit SplitMix hash (matches C++)
# ---------------------------------------------------------------------------
def is_kanji(c: str) -> bool:
    return ("\u4e00" <= c <= "\u9fff") or c == "々"


def is_hira(c: str) -> bool:
    return "\u3041" <= c <= "\u3096"


def is_kata(c: str) -> bool:
    return ("\u30a1" <= c <= "\u30fa") or c == "ー"


def to_kata(c: str) -> str:
    return chr(ord(c) + 0x60) if is_hira(c) else c


def ctx_hash16(tag: int, c_prev: int, c_cur: int, c_next: int) -> int:
    """Deterministic 16-bit SplitMix hash (0..65535), bit-identical to src/awa_g2p.cpp."""
    h = (
        tag * 0x9E3779B97F4A7C15
        + (c_prev + 1) * 0xBF58476D1CE4E5B9
        + (c_cur + 1) * 0x94D049BB133111EB
        + (c_next + 1) * 0x517CC1B727220A95
    ) & 0xFFFFFFFFFFFFFFFF
    h ^= h >> 30
    h = (h * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
    h ^= h >> 27
    h = (h * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
    h ^= h >> 31
    return int(h & 0xFFFF)


def num_to_kanji(s: str) -> str:
    digits = "〇一二三四五六七八九"
    s = s.replace(",", "")
    if not s.isdigit() or len(s) > 12 or (len(s) > 1 and s[0] == "0"):
        return "".join(digits[int(ch)] if ch.isdigit() else ch for ch in s)
    n = int(s)
    if n == 0:
        return "〇"

    def four(v: int) -> str:
        o = ""
        for u, k in [(1000, "千"), (100, "百"), (10, "十"), (1, "")]:
            q, v = divmod(v, u)
            if q:
                o += ("" if (q == 1 and k) else digits[q]) + k
        return o

    out = ""
    for u, k in [(10**8, "億"), (10**4, "万"), (1, "")]:
        q, n = divmod(n, u)
        if q:
            out += ("一千" if (k and q == 1000) else four(q)) + k
    return out


def norm_text_for_g2p(t: str) -> str:
    out = []
    for c in t:
        o = ord(c)
        if 0xFF10 <= o <= 0xFF19:
            out.append(chr(o - 0xFF10 + ord("0")))
        elif 0xFF21 <= o <= 0xFF3A:
            out.append(chr(o - 0xFF21 + ord("A")))
        elif 0xFF41 <= o <= 0xFF5A:
            out.append(chr(o - 0xFF41 + ord("a")))
        else:
            out.append(c)
    s = re.sub(r"[0-9]+(?:,[0-9]{3})*", lambda m: num_to_kanji(m.group(0)), "".join(out))
    res = []
    for c in s:
        if c == "々" and res and is_kanji(res[-1]):
            res.append(res[-1])
        else:
            res.append(c)
    return "".join(res)


# ---------------------------------------------------------------------------
# Bit-level Golomb-Rice & 30-bit Arithmetic / Front-Coding Codecs
# ---------------------------------------------------------------------------
class BitWriter:
    def __init__(self):
        self.bits: List[int] = []

    def put_bits(self, val: int, n: int):
        for i in range(n - 1, -1, -1):
            self.bits.append((val >> i) & 1)

    def put_golomb_rice(self, sorted_vals: List[int], k: int):
        prev = -1
        mask = (1 << k) - 1
        for v in sorted_vals:
            d = v - prev - 1
            prev = v
            q = d >> k
            r = d & mask
            if q:
                self.bits.extend([1] * q)
            self.bits.append(0)
            self.put_bits(r, k)

    def to_bytes(self) -> bytes:
        if not self.bits:
            return b""
        return np.packbits(np.array(self.bits, dtype=np.uint8), bitorder="big").tobytes()


class BitReader:
    def __init__(self, data: bytes):
        self.data = data
        self.bi = 0
        self.nb = len(data) * 8

    def get_bit(self) -> int:
        if self.bi < self.nb:
            b = (self.data[self.bi >> 3] >> (7 - (self.bi & 7))) & 1
            self.bi += 1
            return b
        return 0

    def get_bits(self, n: int) -> int:
        v = 0
        for _ in range(n):
            v = (v << 1) | self.get_bit()
        return v

    def get_golomb_rice(self, count: int, k: int) -> List[int]:
        out = []
        prev = -1
        for _ in range(count):
            q = 0
            while self.get_bit() == 1:
                q += 1
            r = self.get_bits(k)
            prev += 1 + ((q << k) | r)
            out.append(prev)
        return out


def best_gr_k(sorted_vals: List[int]) -> int:
    if not sorted_vals:
        return 3
    prev = -1
    deltas = []
    for v in sorted_vals:
        deltas.append(v - prev - 1)
        prev = v
    best = (1e18, 3)
    for k in range(0, 12):
        bits = sum((d >> k) + 1 + k for d in deltas)
        if bits < best[0]:
            best = (bits, k)
    return best[1]


def build_cdf_from_counts(counts: np.ndarray) -> np.ndarray:
    n = len(counts)
    tot = float(counts.sum())
    if tot <= 0:
        f = np.ones(n, dtype=np.int64)
    else:
        f = np.maximum(1, np.round(counts / tot * (CDF_TOT - n)).astype(np.int64))
    f[int(np.argmax(f))] += CDF_TOT - int(f.sum())
    if f.min() < 1:
        f = np.maximum(1, f)
        f[int(np.argmax(f))] += CDF_TOT - int(f.sum())
    cdf = np.zeros(n + 1, dtype=np.int64)
    cdf[1:] = np.cumsum(f)
    assert cdf[-1] == CDF_TOT
    return cdf


def quantize_probs_u8(counts: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
    n = len(counts)
    mx = float(counts.max()) if n > 0 else 1.0
    if mx <= 0:
        q = np.ones(n, dtype=np.uint8)
    else:
        w = np.sqrt(counts.astype(np.float64) / mx) * 254.0 + 1.0
        q = np.clip(np.round(w), 1, 255).astype(np.uint8)
    return q, build_cdf_from_counts(q.astype(np.float64) ** 2)


def front_encode_strings(strings: List[str]):
    sorted_s = sorted(strings)
    pref_lens, suf_syms = [], []
    prev = ""
    for s in sorted_s:
        p = 0
        m = min(len(prev), len(s), 7)
        while p < m and prev[p] == s[p]:
            p += 1
        pref_lens.append(p)
        for ch in s[p:]:
            suf_syms.append(KANA2ID[ch])
        suf_syms.append(0)
        prev = s
    return sorted_s, pref_lens, suf_syms


def front_decode_strings(pref_lens: List[int], suf_syms: List[int]) -> List[str]:
    out = []
    prev = ""
    si = 0
    for p in pref_lens:
        cur = [prev[:p]]
        while suf_syms[si] != 0:
            cur.append(KANA_LIST[suf_syms[si]])
            si += 1
        si += 1
        s = "".join(cur)
        out.append(s)
        prev = s
    return out


def arith_encode_all(streams) -> bytes:
    TOP = 1 << 30
    HALF = 1 << 29
    QTR = 1 << 28
    low = 0
    high = TOP - 1
    pending = 0
    bits: List[int] = []
    for syms, cdf in streams:
        cdf_l = cdf.tolist()
        for s in syms:
            s = int(s)
            rng = high - low + 1
            high = low + (rng * cdf_l[s + 1]) // CDF_TOT - 1
            low = low + (rng * cdf_l[s]) // CDF_TOT
            while True:
                if high < HALF:
                    bits.append(0)
                    if pending:
                        bits.extend([1] * pending)
                        pending = 0
                elif low >= HALF:
                    bits.append(1)
                    if pending:
                        bits.extend([0] * pending)
                        pending = 0
                    low -= HALF
                    high -= HALF
                elif low >= QTR and high < 3 * QTR:
                    pending += 1
                    low -= QTR
                    high -= QTR
                else:
                    break
                low <<= 1
                high = (high << 1) | 1
    pending += 1
    if low < QTR:
        bits.append(0)
        bits.extend([1] * pending)
    else:
        bits.append(1)
        bits.extend([0] * pending)
    return np.packbits(np.array(bits, dtype=np.uint8), bitorder="big").tobytes()


def arith_decode_all(data: bytes, specs) -> List[List[int]]:
    TOP = 1 << 30
    HALF = 1 << 29
    QTR = 1 << 28
    bit_arr = np.unpackbits(np.frombuffer(data, dtype=np.uint8), bitorder="big").tolist()
    bi = 0
    nb = len(bit_arr)

    def next_bit() -> int:
        nonlocal bi
        if bi < nb:
            b = bit_arr[bi]
            bi += 1
            return b
        return 0

    val = 0
    for _ in range(30):
        val = (val << 1) | next_bit()
    low = 0
    high = TOP - 1
    outs = []
    for n_syms, cdf in specs:
        cdf_l = cdf.tolist()
        ns = len(cdf_l) - 1
        out = []
        for _ in range(n_syms):
            rng = high - low + 1
            scaled = ((val - low + 1) * CDF_TOT - 1) // rng
            lo, hi = 0, ns - 1
            while lo < hi:
                mid = (lo + hi + 1) >> 1
                if cdf_l[mid] <= scaled:
                    lo = mid
                else:
                    hi = mid - 1
            s = lo
            out.append(s)
            high = low + (rng * cdf_l[s + 1]) // CDF_TOT - 1
            low = low + (rng * cdf_l[s]) // CDF_TOT
            while True:
                if high < HALF:
                    pass
                elif low >= HALF:
                    val -= HALF
                    low -= HALF
                    high -= HALF
                elif low >= QTR and high < 3 * QTR:
                    val -= QTR
                    low -= QTR
                    high -= QTR
                else:
                    break
                low <<= 1
                high = (high << 1) | 1
                val = (val << 1) | next_bit()
        outs.append(out)
    return outs


# ---------------------------------------------------------------------------
# AG2U Pack / Unpack & Inference (bit-exact with src/awa_g2p.cpp)
# ---------------------------------------------------------------------------
def pack_ag2u(k_cands: dict, ov2_keys: list, ov3_map: dict, acc_map: dict) -> Tuple[bytes, dict]:
    kanjis = sorted(k_cands.keys(), key=ord)
    cps = [ord(c) - 0x4E00 for c in kanjis]
    k_cp = best_gr_k(cps)

    ov2_sorted = sorted(ov2_keys)
    k_ov2 = best_gr_k(ov2_sorted)

    ov3_sorted = sorted(ov3_map.keys())
    ov3_vals = [ov3_map[k] for k in ov3_sorted]
    k_ov3 = best_gr_k(ov3_sorted)

    ac_sorted = sorted(acc_map.keys())
    ac_vals = [acc_map[k] for k in ac_sorted]
    k_ac = best_gr_k(ac_sorted)

    bw = BitWriter()
    bw.put_golomb_rice(cps, k_cp)
    b_cp_bits = len(bw.bits)
    bw.put_golomb_rice(ov2_sorted, k_ov2)
    b_ov2_bits = len(bw.bits) - b_cp_bits
    bw.put_golomb_rice(ov3_sorted, k_ov3)
    for v in ov3_vals:
        bw.put_bits(v, 2)
    b_ov3_bits = len(bw.bits) - b_cp_bits - b_ov2_bits
    bw.put_golomb_rice(ac_sorted, k_ac)
    for v in ac_vals:
        bw.put_bits(v, 3)
    b_ac_bits = len(bw.bits) - b_cp_bits - b_ov2_bits - b_ov3_bits
    gr_bytes = bw.to_bytes()

    c_all = Counter(r for c in kanjis for r in k_cands[c])
    ranked_r = [r for r, _ in c_all.most_common()]
    cuts = [(0, 16), (16, 64), (64, 224), (224, len(ranked_r))]
    pools, pref_all, suf_all, ns = [], [], [], []
    for a, b in cuts:
        p, pr, sf = front_encode_strings(ranked_r[a:b])
        pools.extend(p); pref_all.extend(pr); suf_all.extend(sf); ns.append(len(p))
    n0, n1, n2, n3 = ns
    r2id = {r: idx for idx, r in enumerate(pools)}

    nc_syms = [len(k_cands[c]) - 1 for c in kanjis]
    tier_syms: List[int] = []
    id_bins: List[List[int]] = [[], [], [], []]
    c0, c1, c2 = n0, n0 + n1, n0 + n1 + n2
    for c in kanjis:
        for r in k_cands[c]:
            rid = r2id[r]
            if rid < c0:
                tier_syms.append(0); id_bins[0].append(rid)
            elif rid < c1:
                tier_syms.append(1); id_bins[1].append(rid - c0)
            elif rid < c2:
                tier_syms.append(2); id_bins[2].append(rid - c1)
            else:
                tier_syms.append(3); id_bins[3].append(rid - c2)

    pr_q, pr_cdf = quantize_probs_u8(np.bincount(pref_all, minlength=8))
    sf_q, sf_cdf = quantize_probs_u8(np.bincount(suf_all, minlength=N_KANA))
    nc_q, nc_cdf = quantize_probs_u8(np.bincount(nc_syms, minlength=4))
    tr_q, tr_cdf = quantize_probs_u8(np.bincount(tier_syms, minlength=4))
    t_cdfs = [build_cdf_from_counts(np.ones(max(nk, 1))) for nk in ns]

    ar_bytes = arith_encode_all([
        (pref_all, pr_cdf),
        (suf_all, sf_cdf),
        (nc_syms, nc_cdf),
        (tier_syms, tr_cdf),
        (id_bins[0], t_cdfs[0]),
        (id_bins[1], t_cdfs[1]),
        (id_bins[2], t_cdfs[2]),
        (id_bins[3], t_cdfs[3]),
    ])

    hdr = struct.pack(
        "<4sHHHHHHHHHHHHHHHBBBB",
        b"AG2U",
        len(kanjis),
        n0, n1, n2, n3,
        len(suf_all),
        len(tier_syms),
        len(id_bins[0]), len(id_bins[1]), len(id_bins[2]),
        len(ov2_sorted), len(ov3_sorted), len(ac_sorted),
        len(gr_bytes),
        0,
        k_cp, k_ov2, k_ov3, k_ac,
    )
    blob = hdr + pr_q.tobytes() + sf_q.tobytes() + nc_q.tobytes() + tr_q.tobytes() + gr_bytes + ar_bytes

    dec = unpack_ag2u(blob)
    assert dec[0] == k_cands, "k_cands round-trip mismatch"
    assert dec[1] == set(ov2_sorted), "ov2 round-trip mismatch"
    assert dec[2] == ov3_map, "ov3 round-trip mismatch"
    assert dec[3] == acc_map, "acc round-trip mismatch"

    def sb(syms, cdf):
        f = (cdf[1:] - cdf[:-1]) / CDF_TOT
        return sum(-math.log2(f[s]) for s in syms) / 8.0

    parts = {
        "hdr": len(hdr) + 108,
        "cp": b_cp_bits / 8.0,
        "rstr": sb(pref_all, pr_cdf) + sb(suf_all, sf_cdf),
        "rids": sb(nc_syms, nc_cdf) + sb(tier_syms, tr_cdf) + sum(sb(id_bins[t], t_cdfs[t]) for t in range(4)),
        "ov": (b_ov2_bits + b_ov3_bits) / 8.0,
        "ac": b_ac_bits / 8.0,
    }
    return blob, parts


def unpack_ag2u(data: bytes):
    assert data[:4] == b"AG2U", f"Expected AG2U, got {data[:4]!r}"
    (
        _, n_k, n0, n1, n2, n3, n_suf, n_rid, n_i0, n_i1, n_i2,
        n_ov2, n_ov3, n_ac, n_gr, _, k_cp, k_ov2, k_ov3, k_ac,
    ) = struct.unpack("<4sHHHHHHHHHHHHHHHBBBB", data[:38])
    at = 38
    pr_q = np.frombuffer(data, dtype=np.uint8, count=8, offset=at); at += 8
    sf_q = np.frombuffer(data, dtype=np.uint8, count=N_KANA, offset=at); at += N_KANA
    nc_q = np.frombuffer(data, dtype=np.uint8, count=4, offset=at); at += 4
    tr_q = np.frombuffer(data, dtype=np.uint8, count=4, offset=at); at += 4
    gr_bytes = data[at : at + n_gr]; at += n_gr
    ar_bytes = data[at:]

    br = BitReader(gr_bytes)
    cps = [v + 0x4E00 for v in br.get_golomb_rice(n_k, k_cp)]
    ov2_keys = set(br.get_golomb_rice(n_ov2, k_ov2))
    ov3_keys = br.get_golomb_rice(n_ov3, k_ov3)
    ov3_vals = [br.get_bits(2) for _ in range(n_ov3)]
    ov3_map = dict(zip(ov3_keys, ov3_vals))
    ac_keys = br.get_golomb_rice(n_ac, k_ac)
    ac_vals = [br.get_bits(3) for _ in range(n_ac)]
    acc_map = dict(zip(ac_keys, ac_vals))

    n_i3 = n_rid - n_i0 - n_i1 - n_i2
    ns = (n0, n1, n2, n3)
    specs = [
        (sum(ns), build_cdf_from_counts(pr_q.astype(np.float64) ** 2)),
        (n_suf, build_cdf_from_counts(sf_q.astype(np.float64) ** 2)),
        (n_k, build_cdf_from_counts(nc_q.astype(np.float64) ** 2)),
        (n_rid, build_cdf_from_counts(tr_q.astype(np.float64) ** 2)),
        (n_i0, build_cdf_from_counts(np.ones(max(n0, 1)))),
        (n_i1, build_cdf_from_counts(np.ones(max(n1, 1)))),
        (n_i2, build_cdf_from_counts(np.ones(max(n2, 1)))),
        (n_i3, build_cdf_from_counts(np.ones(max(n3, 1)))),
    ]
    pref_s, suf_s, nc_s, tr_s, i0_s, i1_s, i2_s, i3_s = arith_decode_all(ar_bytes, specs)

    r_vocab = []
    si = pi = 0
    for cnt in ns:
        s_start = si
        z = 0
        while z < cnt:
            if suf_s[si] == 0:
                z += 1
            si += 1
        r_vocab.extend(front_decode_strings(pref_s[pi : pi + cnt], suf_s[s_start:si]))
        pi += cnt

    offs = [0, n0, n0 + n1, n0 + n1 + n2]
    bins = [i0_s, i1_s, i2_s, i3_s]
    ptrs = [0, 0, 0, 0]
    k_cands = {}
    ri = 0
    for cp, ncm1 in zip(cps, nc_s):
        cl = []
        for _ in range(ncm1 + 1):
            t = tr_s[ri]; ri += 1
            cl.append(r_vocab[offs[t] + bins[t][ptrs[t]]])
            ptrs[t] += 1
        k_cands[chr(cp)] = cl
    return k_cands, ov2_keys, ov3_map, acc_map


def predict_ag2u(text: str, k_cands: dict, ov2_keys: set, ov3_map: dict, acc_map: dict) -> str:
    s = norm_text_for_g2p(text)
    N = len(s)
    toks = []
    i = 0
    while i < N:
        hit = False
        for span in (3, 2):
            if i + span <= N and s[i : i + span] in JUKUJIKUN:
                toks.append((s[i], JUKUJIKUN[s[i : i + span]], False))
                i += span
                hit = True
                break
        if hit:
            continue
        ch = s[i]
        if ch in ("、", ",", "。", ".", "！", "!", "？", "?"):
            toks.append((ch, "", True)); i += 1; continue
        if is_hira(ch):
            k = to_kata(ch)
            if ch == "は":
                prev = s[i - 1] if i > 0 else ""
                nxt = s[i + 1] if i + 1 < N else ""
                if i > 0 and (is_kanji(prev) or prev in "しれのこそれあにでてともんかな" or nxt in "、。 " or is_kanji(nxt)):
                    if not (prev in "おこ" and nxt in "よ"):
                        k = "ワ"
            elif ch == "へ" and i > 0 and (is_kanji(s[i - 1]) or s[i - 1] in "のへと"):
                k = "エ"
            elif ch == "を":
                k = "オ"
            toks.append((ch, k, False))
        elif is_kata(ch):
            toks.append((ch, ch, False))
        elif is_kanji(ch) and ch in k_cands:
            cl = k_cands[ch]
            if len(cl) == 1:
                pred = cl[0]
            else:
                adj_k = (i > 0 and is_kanji(s[i - 1])) or (i + 1 < N and is_kanji(s[i + 1]))
                def_ci = 0 if adj_k else 1
                cp_p = ord(s[i - 1]) if i > 0 else 0
                cp_c = ord(ch)
                cp_n = ord(s[i + 1]) if i + 1 < N else 0
                hs = (ctx_hash16(3, cp_p, cp_c, cp_n), ctx_hash16(2, 0, cp_c, cp_n), ctx_hash16(1, cp_p, cp_c, 0))
                ci = def_ci
                if len(cl) == 2:
                    for h in hs:
                        if h in ov2_keys:
                            ci = 1 - def_ci
                            break
                else:
                    for h in hs:
                        if h in ov3_map and ov3_map[h] < len(cl):
                            ci = ov3_map[h]
                            break
                pred = cl[ci]
            toks.append((ch, pred, False))
        i += 1

    out, cur_kana, cur_fall, pending_pause = [], "", -1, False

    def flush():
        nonlocal cur_kana, cur_fall
        if not cur_kana:
            return
        if out:
            out.append("_" if pending_pause else "/")
        if 0 < cur_fall <= len(cur_kana):
            out.append(cur_kana[:cur_fall] + "'" + cur_kana[cur_fall:])
        else:
            out.append(cur_kana)
        cur_kana, cur_fall = "", -1

    for idx, (ch, r, is_p) in enumerate(toks):
        if is_p:
            flush(); pending_pause = True; continue
        if not r:
            continue
        cp_p = ord(toks[idx - 1][0]) if idx > 0 else 0
        cp_c = ord(ch)
        cp_n = ord(toks[idx + 1][0]) if idx + 1 < len(toks) else 0
        act = 0
        for h in (ctx_hash16(6, cp_p, cp_c, cp_n), ctx_hash16(5, 0, cp_c, cp_n), ctx_hash16(4, cp_p, cp_c, 0)):
            if h in acc_map:
                act = acc_map[h]
                break
        is_head = (act >> 2) & 1
        fall = act & 3
        if idx > 0 and cur_kana and toks[idx - 1][0] in "はがをにでとへも" and (is_kanji(ch) or is_kata(ch)):
            is_head = 1
        if ch == "ま" and idx + 1 < len(toks) and toks[idx + 1][0] in "すし":
            fall = 1
        elif ch == "せ" and idx > 0 and toks[idx - 1][0] == "ま" and idx + 1 < len(toks) and toks[idx + 1][0] == "ん":
            fall = 1
        if is_head and cur_kana:
            flush(); pending_pause = False
        if fall > 0 and cur_fall < 0:
            k = min(fall, len(r))
            if k < len(r) and r[k] in "ァィゥェォャュョヮ":
                k += 1
            cur_fall = len(cur_kana) + k
        cur_kana += r
    flush()
    res = "".join(out)
    if text.rstrip().endswith(("?", "？")):
        res += "？"
    elif text.rstrip().endswith(("!", "！")):
        res += "！"
    return res


# ---------------------------------------------------------------------------
# Dictionary Loader & Corpus Alignment
# ---------------------------------------------------------------------------
def load_kanji_dict(path: str) -> Dict[str, List[str]]:
    """Load candidate readings per kanji from JSON (`{"漢": ["カン"]}`) or binary `mame-yomi.bin`."""
    if path.endswith(".json"):
        data = json.load(open(path, encoding="utf-8"))
        return {k: [r for r in v if r] for k, v in data.items()}
    raw = open(path, "rb").read()
    secs = {}
    i = 0
    while i < len(raw):
        n = raw[i]
        k = raw[i + 1 : i + 1 + n].decode()
        L = struct.unpack("<I", raw[i + 1 + n : i + 5 + n])[0]
        secs[k] = raw[i + 5 + n : i + 5 + n + L]
        i += 5 + n + L
    cps = []
    x = sh = acc = 0
    for b in secs["cp"]:
        x |= (b & 127) << sh
        sh += 7
        if b < 128:
            acc += x
            cps.append(chr(acc))
            x = sh = 0
    rs = [""]
    for b in secs["rs"]:
        if b:
            rs[-1] += KANA_LIST[b]
        else:
            rs.append("")
    chars = {}
    j = 0
    for idx, c in enumerate(cps):
        n = secs["nc"][idx] & 15
        chars[c] = [rs[secs["ri"][j + k] | (secs["rh"][j + k] << 8)] for k in range(n)]
        j += n
    return chars


def align_sentence(text: str, reading: str, kanji_dict: Dict[str, List[str]]):
    kana, head_at, fall_at = [], [], []
    next_head = True
    for ch in reading:
        if ch in ("/", "_"):
            next_head = True
        elif ch == "'":
            if fall_at:
                fall_at[-1] = 1
        elif is_kata(ch):
            kana.append(ch)
            head_at.append(1 if next_head else 0)
            fall_at.append(0)
            next_head = False
    ks = "".join(kana)
    M = len(ks)
    if M == 0:
        return None
    chars = list(norm_text_for_g2p(text))
    N = len(chars)
    cands = []
    for ch in chars:
        if is_hira(ch):
            k = to_kata(ch)
            if ch == "は": cands.append(["ワ", "ハ"])
            elif ch == "へ": cands.append(["エ", "ヘ"])
            elif ch == "を": cands.append(["オ", "ヲ"])
            elif ch in ("う", "い", "お"): cands.append([k, "ー"])
            else: cands.append([k])
        elif is_kata(ch):
            cands.append([ch])
        elif is_kanji(ch):
            rs = list(kanji_dict.get(ch, []))
            ext, seen = [], set()
            for r in rs:
                if r not in seen:
                    ext.append(r); seen.add(r)
                for a, b in [("エイ", "エー"), ("オウ", "オー"), ("ョウ", "ョー"), ("ュウ", "ュー"), ("ウウ", "ウー"), ("イー", "イイ"), ("オオ", "オー")]:
                    if a in r and r.replace(a, b) not in seen:
                        v = r.replace(a, b); ext.append(v); seen.add(v)
                    if b in r and r.replace(b, a) not in seen:
                        v = r.replace(b, a); ext.append(v); seen.add(v)
            if not ext:
                return None
            cands.append(ext)
        else:
            cands.append([""])

    dp = [{} for _ in range(N + 1)]
    dp[0][0] = (0, -1, "")
    for i in range(N):
        if not dp[i]:
            return None
        for j, (cost, _, _) in dp[i].items():
            for ci, r in enumerate(cands[i]):
                L = len(r)
                if j + L <= M and ks[j : j + L] == r:
                    nc = cost + (0 if ci == 0 else 1)
                    if j + L not in dp[i + 1] or nc < dp[i + 1][j + L][0]:
                        dp[i + 1][j + L] = (nc, j, r)
            for span in (2, 3):
                if i + span <= N:
                    sub = "".join(chars[i : i + span])
                    if sub in JUKUJIKUN:
                        jr = JUKUJIKUN[sub]
                        for r in (jr, jr.replace("ー", "ウ"), jr.replace("ー", "イ"), jr.replace("ー", "オ")):
                            L = len(r)
                            if j + L <= M and ks[j : j + L] == r:
                                if j + L not in dp[i + span] or cost < dp[i + span][j + L][0]:
                                    dp[i + span][j + L] = (cost, -(span * 100000 + j), r)
    if M not in dp[N]:
        return None
    res = []
    i, j = N, M
    while i > 0:
        _, pj, r = dp[i][j]
        if pj < 0:
            code = -pj
            span = code // 100000
            pj_real = code % 100000
            hd = head_at[pj_real] if pj_real < M else 0
            fl = 0
            for k in range(pj_real, j):
                if fall_at[k]:
                    fl = k - pj_real + 1
                    break
            for s in range(span - 1, 0, -1):
                res.append((chars[i - span + s], "", 0, 0))
            res.append((chars[i - span], r, hd, fl))
            i -= span
            j = pj_real
        else:
            hd = head_at[pj] if (len(r) > 0 and pj < M) else 0
            fl = 0
            for k in range(pj, j):
                if fall_at[k]:
                    fl = k - pj + 1
                    break
            res.append((chars[i - 1], r, hd, fl))
            i -= 1
            j = pj
    res.reverse()
    return res


def main():
    ap = argparse.ArgumentParser(description="Build standalone awa-tts Kanji G2P + Accent model (.ag2u).")
    ap.add_argument("--corpus", default=None, help="JSONL corpus of {text, reading} pairs.")
    ap.add_argument("--dict", dest="dict_path", default=None, help="Kanji reading dictionary (.json or mame-yomi.bin).")
    ap.add_argument("--max-kanji", type=int, default=1050, help="Maximum number of kanji entries (default: 1050 for ~5.5 KB).")
    ap.add_argument("--min-alt-share", type=float, default=0.14, help="Minimum frequency share for 3rd/4th reading candidate.")
    ap.add_argument("--max-ov2", type=int, default=700, help="Max 2-candidate flip-default context overrides.")
    ap.add_argument("--max-ov3", type=int, default=450, help="Max 3/4-candidate context overrides.")
    ap.add_argument("--max-ac", type=int, default=140, help="Max accent/phrase override entries.")
    ap.add_argument("--val-size", type=int, default=1000, help="Number of tail sentences held out for evaluation.")
    ap.add_argument("--out", default="out/awa-g2p.ag2u", help="Output .ag2u path.")
    ap.add_argument("--verify", default=None, help="Verify an existing .ag2u binary and run sample predictions.")
    args = ap.parse_args()

    if args.verify:
        raw = open(args.verify, "rb").read()
        kc, ov2s, ov3m, acm = unpack_ag2u(raw)
        repacked, parts = pack_ag2u(kc, list(ov2s), ov3m, acm)
        pstr = " ".join(f"{k}={v:.0f}B" for k, v in parts.items())
        print(
            f"[VERIFY] {args.verify}: size={len(raw)} B (repacked={len(repacked)} B, exact_match={raw == repacked}) | "
            f"kanji={len(kc)} ov2={len(ov2s)} ov3={len(ov3m)} ac={len(acm)} | {pstr}"
        )
        assert raw == repacked, "AG2U round-trip mismatch!"
        for t in [
            "今日はいい天気ですね。お散歩に出かけませんか？",
            "朝の駅は人が多くて、改札を出るまでに5分もかかった。",
        ]:
            print(f"  IN : {t}\n  OUT: {predict_ag2u(t, kc, ov2s, ov3m, acm)}")
        return

    if not args.corpus or not args.dict_path:
        ap.error("--corpus and --dict are required unless --verify is used.")

    kanji_dict = load_kanji_dict(args.dict_path)
    rows = [json.loads(line) for line in open(args.corpus, encoding="utf-8") if line.strip()]
    aligned = []
    for idx, o in enumerate(rows):
        al = align_sentence(o["text"], o["reading"], kanji_dict)
        if al is not None:
            aligned.append((idx, o["text"], o["reading"], al))
    split = max(1, len(rows) - args.val_size)
    train_al = [x for x in aligned if x[0] < split]
    test_al = [x for x in aligned if x[0] >= split]
    print(f"Aligned {len(aligned)}/{len(rows)} sentences (train={len(train_al)}, test={len(test_al)})", flush=True)

    on_cnt, kun_cnt, tot_cnt = defaultdict(Counter), defaultdict(Counter), defaultdict(Counter)
    kanji_freq = Counter()
    for _, _, _, al in train_al:
        L = len(al)
        for i, (ch, r, _, _) in enumerate(al):
            if not is_kanji(ch) or not r:
                continue
            kanji_freq[ch] += 1
            tot_cnt[ch][r] += 1
            adj_k = (i > 0 and is_kanji(al[i - 1][0])) or (i + 1 < L and is_kanji(al[i + 1][0]))
            (on_cnt if adj_k else kun_cnt)[ch][r] += 1

    raw_kc = Counter(ch for o in rows for ch in o["text"] if is_kanji(ch) and ch in kanji_dict)
    top_kanji = [c for c, _ in kanji_freq.most_common(args.max_kanji)]
    seen_k = set(top_kanji)
    for ch, _ in raw_kc.most_common(args.max_kanji + 200):
        if ch not in seen_k and len(top_kanji) < args.max_kanji:
            top_kanji.append(ch); seen_k.add(ch)

    k_cands = {}
    for ch in top_kanji:
        t_top = tot_cnt[ch].most_common()
        m_list = [r for r in kanji_dict.get(ch, []) if r]
        if ch in NUM_DEFAULT:
            r_on = r_kun = NUM_DEFAULT[ch]
        elif t_top:
            r_on = on_cnt[ch].most_common(1)[0][0] if on_cnt[ch] else (m_list[0] if m_list else t_top[0][0])
            r_kun = kun_cnt[ch].most_common(1)[0][0] if kun_cnt[ch] else r_on
        else:
            r_on = m_list[0] if m_list else ""
            r_kun = m_list[1] if len(m_list) > 1 else r_on
        if not r_on:
            continue
        cl = [r_on]
        ctot = sum(tot_cnt[ch].values())
        if r_kun and r_kun != r_on and (ctot == 0 or tot_cnt[ch][r_kun] >= 2):
            cl.append(r_kun)
        for r, cnt in t_top:
            if r and r not in cl and (cnt >= 6 or (cnt >= 3 and cnt / max(ctot, 1) >= args.min_alt_share)) and len(cl) < 4:
                cl.append(r)
        k_cands[ch] = cl

    ov2_flip_gain, ov2_keep_cost = Counter(), Counter()
    ov3_cnts, ov3_def_ok = defaultdict(Counter), Counter()
    for _, _, _, al in train_al:
        L = len(al)
        for i, (ch, true_r, _, _) in enumerate(al):
            if not is_kanji(ch) or ch not in k_cands:
                continue
            cl = k_cands[ch]
            if len(cl) <= 1 or true_r not in cl:
                continue
            ci = cl.index(true_r)
            adj_k = (i > 0 and is_kanji(al[i - 1][0])) or (i + 1 < L and is_kanji(al[i + 1][0]))
            def_ci = 0 if adj_k else 1
            cp_p = ord(al[i - 1][0]) if i > 0 else 0
            cp_c = ord(ch)
            cp_n = ord(al[i + 1][0]) if i + 1 < L else 0
            hs = (ctx_hash16(1, cp_p, cp_c, 0), ctx_hash16(2, 0, cp_c, cp_n), ctx_hash16(3, cp_p, cp_c, cp_n))
            if len(cl) == 2:
                for h in hs:
                    if ci != def_ci: ov2_flip_gain[h] += 1
                    else: ov2_keep_cost[h] += 1
            else:
                for h in hs:
                    ov3_cnts[h][ci] += 1
                    if ci == def_ci: ov3_def_ok[h] += 1

    ov2_ranked = sorted(
        [(g - ov2_keep_cost[h], g / (g + ov2_keep_cost[h]), h)
         for h, g in ov2_flip_gain.items()
         if g - ov2_keep_cost[h] >= 2 and g / (g + ov2_keep_cost[h]) >= 0.72],
        reverse=True,
    )
    ov2_keys = [h for _, _, h in ov2_ranked[: args.max_ov2]]
    ov2_set = set(ov2_keys)

    ov3_ranked = []
    for h, cnts in ov3_cnts.items():
        best_ci, best_n = cnts.most_common(1)[0]
        tot_n = sum(cnts.values())
        net = best_n - ov3_def_ok[h]
        if net >= 2 and best_n / tot_n >= 0.72:
            ov3_ranked.append((net, best_n / tot_n, h, best_ci))
    ov3_ranked.sort(reverse=True)
    ov3_map = {}
    for _, _, h, ci in ov3_ranked:
        if len(ov3_map) >= args.max_ov3:
            break
        ov3_map.setdefault(h, ci)

    acc_cnts = defaultdict(Counter)
    for _, _, _, al in train_al:
        L = len(al)
        for i, (ch, r, hd, fl) in enumerate(al):
            if not r:
                continue
            act = ((1 if hd else 0) << 2) | min(fl, 3)
            cp_p = ord(al[i - 1][0]) if i > 0 else 0
            cp_c = ord(ch)
            cp_n = ord(al[i + 1][0]) if i + 1 < L else 0
            for h in (ctx_hash16(4, cp_p, cp_c, 0), ctx_hash16(5, 0, cp_c, cp_n), ctx_hash16(6, cp_p, cp_c, cp_n)):
                acc_cnts[h][act] += 1
    acc_ranked = []
    for h, cnts in acc_cnts.items():
        best_act, best_n = cnts.most_common(1)[0]
        tot_n = sum(cnts.values())
        if best_act != 0 and best_n >= 5 and best_n / tot_n >= 0.74:
            acc_ranked.append((best_n - (tot_n - best_n), h, best_act))
    acc_ranked.sort(reverse=True)
    acc_map = {}
    for _, h, act in acc_ranked:
        if len(acc_map) >= args.max_ac:
            break
        acc_map.setdefault(h, act)

    blob, parts = pack_ag2u(k_cands, ov2_keys, ov3_map, acc_map)
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "wb") as f:
        f.write(blob)

    tot_k = ok_k = 0
    for _, _, _, al in test_al:
        L = len(al)
        for i, (ch, true_r, _, _) in enumerate(al):
            if not is_kanji(ch) or not true_r:
                continue
            tot_k += 1
            if ch not in k_cands:
                continue
            cl = k_cands[ch]
            if len(cl) == 1:
                pred = cl[0]
            else:
                adj_k = (i > 0 and is_kanji(al[i - 1][0])) or (i + 1 < L and is_kanji(al[i + 1][0]))
                def_ci = 0 if adj_k else 1
                cp_p = ord(al[i - 1][0]) if i > 0 else 0
                cp_c = ord(ch)
                cp_n = ord(al[i + 1][0]) if i + 1 < L else 0
                hs = (ctx_hash16(3, cp_p, cp_c, cp_n), ctx_hash16(2, 0, cp_c, cp_n), ctx_hash16(1, cp_p, cp_c, 0))
                ci = def_ci
                if len(cl) == 2:
                    for h in hs:
                        if h in ov2_set:
                            ci = 1 - def_ci
                            break
                else:
                    for h in hs:
                        if h in ov3_map and ov3_map[h] < len(cl):
                            ci = ov3_map[h]
                            break
                pred = cl[ci]
            if pred == true_r:
                ok_k += 1

    acc = ok_k / max(tot_k, 1) * 100.0
    pstr = " ".join(f"{k}={v:.0f}B" for k, v in parts.items())
    print(
        f"[DONE] {args.out} = EXACT {len(blob)} B ({len(blob)/1024:.2f} KB) | "
        f"K={len(k_cands)} ov={len(ov2_keys)+len(ov3_map)} ac={len(acc_map)} | "
        f"held-out acc={acc:.2f}% ({ok_k}/{tot_k}) | {pstr}",
        flush=True,
    )


if __name__ == "__main__":
    main()
