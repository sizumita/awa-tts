"""Shared primitives for training awa-tts acoustic models (K2FN 1.5-2.0 KB & A5V2 512-768 B).

Completely self-contained (PyTorch + NumPy only). Includes:
  - Layout ja-l1-1 phoneme vocabulary (56 symbols)
  - 0-byte deterministic 24-dim articulatory features & 36->56 phoneme factorization
  - 0-byte deterministic 16-dim Japanese prosody v2 features
  - 0-byte Mel-warped DCT basis & analytic Japanese physical spectral prior
  - Exact 30-bit integer Range Coder + 2-byte Spike-and-Laplace prior fitting
  - Anti-saturation 5-bit Rate-Distortion STE quantizer (sat15 = 0)
  - Native anti-harshness / linear-power 5-band / breathiness acoustic loss
  - Stratified acoustic feature cache loader & 24 kHz physical vocoder
"""
from __future__ import annotations

import math
import struct
import time
from typing import List, Optional, Tuple

import numpy as np

try:
    import torch
    import torch.nn.functional as F
except ImportError:  # Allow pure-NumPy inspection/codec utilities without PyTorch
    torch = None
    F = None


# ---------------------------------------------------------------------------
# Constants (must match src/awa_tts.cpp bit-for-bit)
# ---------------------------------------------------------------------------
SR = 24000.0
HOP = 256
N_FFT_H = 512
N_BINS_H = N_FFT_H // 2 + 1  # 257
N_FFT_N = 256
N_BINS_N = N_FFT_N // 2 + 1  # 129

N_PHASE_16 = 16  # K2FN loud-vowel anti-causal glottal phase coeffs
N_PHASE_12 = 12  # A5V2 4-bit packed glottal phase coeffs

# Default warm loud-vowel glottal phase dispersion (used when --glottal-phase is omitted)
DEFAULT_GLOTTAL_PHASE_16 = np.array(
    [
        5.64694, 2.44553, -2.26767, -1.73410,
        0.00000, 0.66696, -1.33392, -1.02267,
        -0.26678, 0.17786, -0.40018, -0.08893,
        -0.88928, 0.17786, 0.26678, -1.24500,
    ],
    dtype=np.float32,
)

# 5-bit symmetric quantizer & 30-bit integer range coder parameters
QMAX = 15              # 31 signed levels: -15..0..+15 (stored as 0..30, 15 == 0)
N_SYM = 2 * QMAX + 1   # 31
CDF_TOT = 1 << 14      # 16384
LOG_STEP_B = 0.038     # exp(-127*0.038)=0.0080 .. exp(+127*0.038)=124.7

# Phoneme vocabulary (layout ja-l1-1, 56 symbols)
SYMBOLS = (
    "<pad> <bos> <eos> <sp> <unk> _ ? ! "
    "a i u e o A I U E O "
    "k g s z t d n h b p m y r w f j v N cl "
    "sh ch ts ky gy hy by py my ny ry fy ty dy kw gw"
).split(" ")
SYM2ID = {s: i for i, s in enumerate(SYMBOLS)}
VOCAB = len(SYMBOLS)  # 56

ID_BOS = SYM2ID["<bos>"]
ID_EOS = SYM2ID["<eos>"]
ID_SP = SYM2ID["<sp>"]
ID_PAU = SYM2ID["_"]
ID_Q = SYM2ID["?"]
ID_EX = SYM2ID["!"]
ID_CL = SYM2ID["cl"]
ID_N = SYM2ID["N"]

VOWEL_IDS = {SYM2ID[v] for v in ["a", "i", "u", "e", "o"]}
VOICELESS_V_IDS = {SYM2ID[v] for v in ["A", "I", "U", "E", "O"]}
BREAK_IDS = {ID_BOS, ID_EOS, ID_SP, ID_PAU, ID_Q, ID_EX}
MAJOR_BREAK_IDS = {ID_PAU, ID_EOS, ID_Q, ID_EX}
VOICELESS_FRIC_IDS = (
    {SYM2ID[s] for s in ["s", "sh", "h", "f", "ch", "ts", "t", "k", "p", "hy", "ky", "py", "ty"]}
    | VOICELESS_V_IDS
)
VOICED_FRIC_IDS = {SYM2ID[s] for s in ["z", "j", "v"]}

N_PROS_FEAT = 12
N_PROS_V2 = 16


# ---------------------------------------------------------------------------
# Zero-Byte Deterministic Linguistic & Physical Matrices
# ---------------------------------------------------------------------------
_VOWEL_PROPS = {
    "a": (0.0, 1.0, 0.0, 0.0, 0.0),
    "i": (1.0, 0.0, 1.0, 0.0, 0.0),
    "u": (1.0, 0.0, 0.0, 1.0, 0.7),
    "e": (0.0, 0.3, 1.0, 0.0, 0.0),
    "o": (0.0, 0.3, 0.0, 1.0, 1.0),
}

_CONS_PROPS = {
    "k":  (0, 15, 22, 0.0), "g":  (1, 15, 22, 0.0),
    "s":  (0, 16, 21, 0.0), "z":  (1, 16, 21, 0.0),
    "t":  (0, 15, 21, 0.0), "d":  (1, 15, 21, 0.0),
    "n":  (1, 18, 21, 0.0), "h":  (0, 16,  0, 0.0),
    "b":  (1, 15, 20, 0.0), "p":  (0, 15, 20, 0.0),
    "m":  (1, 18, 20, 0.0), "y":  (1, 19, 22, 1.0),
    "r":  (1, 19, 21, 0.0), "w":  (1, 19, 20, 0.5),
    "f":  (0, 16, 20, 0.0), "j":  (1, 17, 22, 1.0),
    "v":  (1, 16, 20, 0.0),
    "sh": (0, 16, 22, 1.0), "ch": (0, 17, 22, 1.0), "ts": (0, 17, 21, 0.0),
    "ky": (0, 15, 22, 1.0), "gy": (1, 15, 22, 1.0),
    "hy": (0, 16, 22, 1.0), "by": (1, 15, 20, 1.0), "py": (0, 15, 20, 1.0),
    "my": (1, 18, 20, 1.0), "ny": (1, 18, 21, 1.0), "ry": (1, 19, 21, 1.0),
    "fy": (0, 16, 20, 1.0), "ty": (0, 15, 21, 1.0), "dy": (1, 15, 21, 1.0),
    "kw": (0, 15, 22, 0.5), "gw": (1, 15, 22, 0.5),
}


def build_articulatory_matrix() -> np.ndarray:
    """Zero-byte deterministic Japanese articulatory feature matrix (56, 24)."""
    mat = np.zeros((VOCAB, 24), dtype=np.float32)
    for i, s in enumerate(SYMBOLS):
        if s in ("<pad>", "<bos>", "<eos>", "<sp>", "<unk>"):
            mat[i, 0] = 1.0
            if s == "<bos>":
                mat[i, 1] = 1.0
            elif s == "<eos>":
                mat[i, 2] = 1.0
            elif s == "<sp>":
                mat[i, 3] = 1.0
        elif s in ("_", "?", "!"):
            mat[i, 3] = 1.0
            if s == "?":
                mat[i, 4] = 1.0
            elif s == "!":
                mat[i, 5] = 1.0
        elif s.lower() in _VOWEL_PROPS:
            mat[i, 6] = 1.0
            if s.isupper():
                mat[i, 7] = 1.0
            else:
                mat[i, 14] = 1.0
            mat[i, 8:13] = _VOWEL_PROPS[s.lower()]
        elif s == "N":
            mat[i, 13] = 1.0
            mat[i, 14] = 1.0
            mat[i, 18] = 1.0
            mat[i, 22] = 0.5
            mat[i, 23] = -1.0
        elif s == "cl":
            mat[i, 13] = 1.0
            mat[i, 15] = 1.0
            mat[i, 23] = -0.5
        elif s in _CONS_PROPS:
            voiced, manner, place, pal = _CONS_PROPS[s]
            mat[i, 13] = 1.0
            mat[i, 14] = float(voiced)
            mat[i, manner] = 1.0
            if place > 0:
                mat[i, place] = 1.0
            mat[i, 23] = pal
    norms = np.linalg.norm(mat, axis=1, keepdims=True)
    return np.where(norms > 1e-6, mat / norms, mat)


CORE_SYMS = [
    "<bos>", "<eos>", "<sp>", "_", "?", "!",
    "a", "i", "u", "e", "o",
    "k", "g", "s", "z", "t", "d", "n", "h", "b", "p", "m", "y", "r", "w", "f", "j", "v",
    "N", "cl", "sh", "ch", "ts",
]
N_BASE_TOK = len(CORE_SYMS) + 3  # 36

_DERIVED = {
    "<pad>": ("<sp>", None),
    "<unk>": ("<sp>", None),
    "A": ("a", 33), "I": ("i", 33), "U": ("u", 33), "E": ("e", 33), "O": ("o", 33),
    "ky": ("k", 34), "gy": ("g", 34), "hy": ("h", 34), "by": ("b", 34), "py": ("p", 34),
    "my": ("m", 34), "ny": ("n", 34), "ry": ("r", 34), "fy": ("f", 34), "ty": ("t", 34), "dy": ("d", 34),
    "kw": ("k", 35), "gw": ("g", 35),
}


def build_phoneme_factor_matrix() -> np.ndarray:
    """Zero-byte deterministic (56, 36) matrix mapping 36 base phoneme rows to all 56 symbols."""
    core_idx = {s: i for i, s in enumerate(CORE_SYMS)}
    M = np.zeros((VOCAB, N_BASE_TOK), dtype=np.float32)
    for i, s in enumerate(SYMBOLS):
        if s in core_idx:
            M[i, core_idx[s]] = 1.0
        else:
            base_s, delta_idx = _DERIVED[s]
            M[i, core_idx[base_s]] = 1.0
            if delta_idx is not None:
                M[i, delta_idx] = 1.0
    return M


def compute_prosody_features_np(ids: np.ndarray, pit: np.ndarray) -> np.ndarray:
    """Compute (L, 12) deterministic Japanese Fujisaki prosody features from (ids, pit)."""
    L = len(ids)
    feat = np.zeros((L, N_PROS_FEAT), dtype=np.float32)
    is_q = 1.0 if np.any(ids == ID_Q) else 0.0

    phrases: List[Tuple[int, int]] = []
    start = None
    for i in range(L):
        if ids[i] in BREAK_IDS:
            if start is not None:
                phrases.append((start, i))
                start = None
        else:
            if start is None:
                start = i
    if start is not None:
        phrases.append((start, L))

    cum_falls = 0
    for ps, pe in phrases:
        plen = max(pe - ps, 1)
        seen_fall = False
        had_fall = False
        for idx, i in enumerate(range(ps, pe)):
            feat[i, 6] = idx / max(plen - 1, 1)
            feat[i, 7] = math.exp(-(pe - 1 - i) / 2.0)
            feat[i, 8] = min(cum_falls / 4.0, 1.0)
            if seen_fall and pit[i] == 1:
                feat[i, 9] = 1.0
            if pit[i] == 3:
                seen_fall = True
                had_fall = True
        if had_fall:
            cum_falls += 1
        if pe < L and ids[pe] == ID_PAU:
            cum_falls = max(0, cum_falls - 2)

    denom = max(L - 1, 1)
    for i in range(L):
        p = int(pit[i])
        if 0 <= p <= 3:
            feat[i, p] = 1.0
        feat[i, 4] = i / denom
        feat[i, 5] = math.exp(-(L - 1 - i) / 4.0)
        feat[i, 10] = is_q * (0.2 + 0.8 * math.exp(-(L - 1 - i) / 5.0))
        tok = int(ids[i])
        if tok in VOWEL_IDS:
            feat[i, 11] = 1.0
        elif tok == ID_N:
            feat[i, 11] = 0.5
        elif tok in VOICELESS_V_IDS or tok == ID_CL:
            feat[i, 11] = -0.5
        elif tok in BREAK_IDS:
            feat[i, 11] = -1.0
    return feat


def compute_prosody_v2_np(ids: np.ndarray, pit: np.ndarray) -> np.ndarray:
    """Compute (L, 16) Prosody v2 features (base 12 + major-pause hold / utterance-final / fricative flags)."""
    L = len(ids)
    base = compute_prosody_features_np(ids, pit)
    extra = np.zeros((L, 4), dtype=np.float32)
    for i in range(L):
        tok = int(ids[i])
        nxt = int(ids[i + 1]) if i + 1 < L else ID_EOS
        if (tok in VOWEL_IDS or tok == ID_N) and (nxt in MAJOR_BREAK_IDS):
            extra[i, 0] = 1.0
        if i >= L - 3 and tok not in MAJOR_BREAK_IDS and tok != ID_BOS:
            extra[i, 1] = 1.0
        if tok in MAJOR_BREAK_IDS or tok == ID_BOS:
            extra[i, 2] = 1.0
        if tok in VOICELESS_FRIC_IDS:
            extra[i, 3] = 1.0
        elif tok in VOICED_FRIC_IDS:
            extra[i, 3] = 0.5
    return np.concatenate([base, extra], axis=-1)


def build_analytic_spectral_prior(ch: int, cn: int) -> Tuple[np.ndarray, np.ndarray]:
    """Zero-byte deterministic Japanese physical spectral prior in Mel-DCT space: (56, ch), (56, cn)."""
    mel_max = math.log1p(12000.0 / 700.0)
    mel_h = np.linspace(0.0, mel_max, 64, dtype=np.float64)
    hz_h = 700.0 * np.expm1(mel_h)
    th_h = (mel_h / mel_max) * math.pi
    Bh = np.cos(np.outer(np.arange(ch, dtype=np.float64), th_h))
    Bh_pinv = np.linalg.pinv(Bh.T)

    mel_n = np.linspace(0.0, mel_max, 32, dtype=np.float64)
    hz_n = 700.0 * np.expm1(mel_n)
    th_n = (mel_n / mel_max) * math.pi
    Bn = np.cos(np.outer(np.arange(cn, dtype=np.float64), th_n))
    Bn_pinv = np.linalg.pinv(Bn.T)

    def hz_to_mel_norm(hz: float) -> float:
        return math.log1p(hz / 700.0) / mel_max

    def formant_bump(hz_arr: np.ndarray, center_hz: float, bw_mel: float, amp: float) -> np.ndarray:
        m = np.log1p(hz_arr / 700.0) / mel_max
        mc = hz_to_mel_norm(center_hz)
        return amp * np.exp(-0.5 * ((m - mc) / bw_mel) ** 2)

    mh_n = mel_h / mel_max
    mn_n = mel_n / mel_max

    sh = np.zeros((VOCAB, 64), dtype=np.float64)
    sn = np.zeros((VOCAB, 32), dtype=np.float64)

    for idx in [0, 1, 2, 3, 4, 5, 6, 7, 36]:
        sh[idx] = -5.5
        sn[idx] = -4.5

    vowels = {
        8:  (820, 1400, 2850),  # a
        9:  (320, 2550, 3300),  # i
        10: (370, 1450, 2650),  # u
        11: (540, 2150, 2950),  # e
        12: (520,  980, 2750),  # o
    }
    for vid, (f1, f2, f3) in vowels.items():
        base_tilt = 1.6 - 3.6 * mh_n
        sh[vid] = (
            base_tilt
            + formant_bump(hz_h, f1, 0.065, 2.2)
            + formant_bump(hz_h, f2, 0.075, 1.7)
            + formant_bump(hz_h, f3, 0.080, 0.9)
        )
        sn[vid] = -1.8 + 0.8 * mn_n + formant_bump(hz_n, f2, 0.12, 0.7)
        sh[vid + 5] = -4.0
        sn[vid + 5] = (
            -1.2 + 1.2 * mn_n
            + formant_bump(hz_n, f2, 0.12, 1.4)
            + formant_bump(hz_n, f3, 0.12, 1.0)
        )

    for nid in [24, 28, 35, 45, 46]:
        sh[nid] = 1.0 - 4.8 * mh_n + formant_bump(hz_h, 300, 0.08, 2.2) + formant_bump(hz_h, 1200, 0.10, 0.8)
        sn[nid] = -2.8 - 0.5 * mn_n

    for lid in [29, 30, 31, 47]:
        sh[lid] = 0.8 - 3.8 * mh_n + formant_bump(hz_h, 420, 0.09, 1.5) + formant_bump(hz_h, 1650, 0.11, 1.1)
        sn[lid] = -2.2 + 0.3 * mn_n

    for zid in [19, 21, 23, 26, 33, 34, 41, 43, 50, 52]:
        sh[zid] = -0.8 - 4.2 * mh_n + formant_bump(hz_h, 280, 0.09, 1.6)
        fric_f = 5200 if zid == 21 else (3600 if zid == 33 else 2200)
        sn[zid] = -1.6 + formant_bump(hz_n, fric_f, 0.14, 1.8)

    for kid in [18, 22, 27, 40, 44, 49, 51]:
        sh[kid] = -4.2
        burst_f = 2600 if kid in (18, 40, 51) else (4200 if kid in (22, 49) else 1500)
        sn[kid] = -1.4 + formant_bump(hz_n, burst_f, 0.16, 1.8)

    fric_center = {20: 6800, 39: 6200, 37: 3800, 38: 4000, 25: 2200, 42: 3200, 32: 2600, 48: 3000}
    for fid, cf in fric_center.items():
        sh[fid] = -4.6
        sn[fid] = -1.0 + 1.0 * mn_n + formant_bump(hz_n, cf, 0.15, 2.8)

    P_h = (sh @ Bh_pinv.T).astype(np.float32)
    P_n = (sn @ Bn_pinv.T).astype(np.float32)
    P_h -= P_h.mean(axis=0, keepdims=True)
    P_n -= P_n.mean(axis=0, keepdims=True)
    return P_h, P_n


def build_analytic_spectral_prior_mel(n_mh: int = 64, n_mn: int = 32) -> Tuple[np.ndarray, np.ndarray]:
    """Zero-byte Japanese vocal-tract physical spectrum directly in Mel-64 (voiced) & Mel-32 (noise)."""
    mel_max = math.log1p(12000.0 / 700.0)
    mel_h = np.linspace(0.0, mel_max, n_mh, dtype=np.float64)
    hz_h = 700.0 * np.expm1(mel_h)
    mel_n = np.linspace(0.0, mel_max, n_mn, dtype=np.float64)
    hz_n = 700.0 * np.expm1(mel_n)

    def bump(hz_arr, center_hz, bw_mel, amp):
        m = np.log1p(hz_arr / 700.0) / mel_max
        mc = math.log1p(center_hz / 700.0) / mel_max
        return amp * np.exp(-0.5 * ((m - mc) / bw_mel) ** 2)

    mh_n = mel_h / mel_max
    mn_n = mel_n / mel_max
    sh = np.zeros((VOCAB, n_mh), dtype=np.float64)
    sn = np.zeros((VOCAB, n_mn), dtype=np.float64)

    for idx in [0, 1, 2, 3, 4, 5, 6, 7, 36]:
        sh[idx] = -5.5
        sn[idx] = -4.5
    vowels = {8: (820, 1400, 2850), 9: (320, 2550, 3300), 10: (370, 1450, 2650), 11: (540, 2150, 2950), 12: (520, 980, 2750)}
    for vid, (f1, f2, f3) in vowels.items():
        sh[vid] = 1.6 - 3.6 * mh_n + bump(hz_h, f1, 0.065, 2.2) + bump(hz_h, f2, 0.075, 1.7) + bump(hz_h, f3, 0.080, 0.9)
        sn[vid] = -1.8 + 0.8 * mn_n + bump(hz_n, f2, 0.12, 0.7)
        sh[vid + 5] = -4.0
        sn[vid + 5] = -1.2 + 1.2 * mn_n + bump(hz_n, f2, 0.12, 1.4) + bump(hz_n, f3, 0.12, 1.0)
    for nid in [24, 28, 35, 45, 46]:
        sh[nid] = 1.0 - 4.8 * mh_n + bump(hz_h, 300, 0.08, 2.2) + bump(hz_h, 1200, 0.10, 0.8)
        sn[nid] = -2.8 - 0.5 * mn_n
    for lid in [29, 30, 31, 47]:
        sh[lid] = 0.8 - 3.8 * mh_n + bump(hz_h, 420, 0.09, 1.5) + bump(hz_h, 1650, 0.11, 1.1)
        sn[lid] = -2.2 + 0.3 * mn_n
    for zid in [19, 21, 23, 26, 33, 34, 41, 43, 50, 52]:
        sh[zid] = -0.8 - 4.2 * mh_n + bump(hz_h, 280, 0.09, 1.6)
        fric_f = 5200 if zid == 21 else (3600 if zid == 33 else 2200)
        sn[zid] = -1.6 + bump(hz_n, fric_f, 0.14, 1.8)
    for kid in [18, 22, 27, 40, 44, 49, 51]:
        sh[kid] = -4.2
        burst_f = 2600 if kid in (18, 40, 51) else (4200 if kid in (22, 49) else 1500)
        sn[kid] = -1.4 + bump(hz_n, burst_f, 0.16, 1.8)
    fric_c = {20: 6800, 39: 6200, 37: 3800, 38: 4000, 25: 2200, 42: 3200, 32: 2600, 48: 3000}
    for fid, cf in fric_c.items():
        sh[fid] = -4.6
        sn[fid] = -1.0 + 1.0 * mn_n + bump(hz_n, cf, 0.15, 2.8)
    sh -= sh.mean(axis=0, keepdims=True)
    sn -= sn.mean(axis=0, keepdims=True)
    return sh.astype(np.float32), sn.astype(np.float32)


def build_duration_prior_56() -> np.ndarray:
    """Zero-byte Japanese phoneme log1p(d) duration prior."""
    p = np.full(VOCAB, 1.20, dtype=np.float32)
    p[[0, 3, 4]] = 1.60
    p[[1, 2]] = 2.85
    p[[5, 6, 7]] = 3.50
    p[[8, 9, 10, 11, 12]] = 2.40
    p[[13, 14, 15, 16, 17]] = 2.20
    p[[35, 36]] = 2.15
    p[[20, 25, 32, 37, 38, 39, 42, 48]] = 1.32
    p -= 1.80
    return p


def build_cheb_layer_basis(n_loops: int) -> np.ndarray:
    """Zero-byte 3-dim Chebyshev layer basis [1, t, 2t^2 - 1] for t in [-1, 1]."""
    t = np.linspace(-1.0, 1.0, n_loops, dtype=np.float32)
    return np.stack([np.ones_like(t), t, 2.0 * t * t - 1.0], axis=-1)


def fujisaki_f0_prior(pros: torch.Tensor) -> torch.Tensor:
    """Zero-byte deterministic Japanese Fujisaki pitch contour prior -> (B, L, 3)."""
    p_lo, p_hi, p_fl = pros[..., 1], pros[..., 2], pros[..., 3]
    decl = -0.14 * pros[..., 4] - 0.12 * pros[..., 8] - 0.08 * pros[..., 9]
    q_rise = 0.28 * pros[..., 10]
    c0 = decl - 0.08 * p_lo + 0.10 * p_hi + 0.16 * p_fl
    c1 = decl - 0.08 * p_lo + 0.12 * p_hi + 0.14 * p_fl + 0.4 * q_rise
    c2 = decl - 0.09 * p_lo + 0.10 * p_hi - 0.04 * p_fl + q_rise
    return torch.stack([c0, c1, c2], dim=-1)


def coarticulate_prior(x: torch.Tensor, kern: torch.Tensor) -> torch.Tensor:
    """Zero-byte 5-tap symmetric exponential coarticulation smoothing along time (B, T, C)."""
    B, T, C = x.shape
    xt = F.pad(x.transpose(1, 2).reshape(B * C, 1, T), (2, 2), mode="replicate")
    return F.conv1d(xt, kern).reshape(B, C, T).transpose(1, 2)


def pack_i4_deltas(ql_vec: np.ndarray) -> bytes:
    """Pack per-channel int8 log_steps (even len) as 1 B base + len/2 B signed 4-bit deltas (-7..+7)."""
    base = int(np.clip(round(float(np.median(ql_vec))), -127, 127))
    d = np.clip(ql_vec - base, -7, 7).astype(np.int32)
    packed = bytearray(len(d) // 2)
    for i in range(0, len(d), 2):
        packed[i // 2] = (int(d[i] + 8) & 0x0F) | ((int(d[i + 1] + 8) & 0x0F) << 4)
    return struct.pack("<b", base) + bytes(packed)


def unpack_i4_deltas(data: bytes, at: int, ch: int) -> Tuple[np.ndarray, int]:
    base = struct.unpack_from("<b", data, at)[0]; at += 1
    out = np.zeros(ch, dtype=np.float32)
    for i in range(0, ch, 2):
        b = data[at + i // 2]
        out[i] = float(base + (b & 0x0F) - 8)
        out[i + 1] = float(base + ((b >> 4) & 0x0F) - 8)
    at += ch // 2
    return out, at


# ---------------------------------------------------------------------------
# Exact 30-Bit Integer Range Coder & 2-Byte Spike-and-Laplace Prior
# ---------------------------------------------------------------------------
def build_spike_laplace_cdf(p0_byte: int, beta_byte: int) -> np.ndarray:
    """Build exact integer CDF of length 32 (total = 16384) from 2 bytes (p0, beta)."""
    p0 = 0.05 + (p0_byte / 255.0) * 0.90
    beta = 0.15 + (beta_byte / 255.0) * 2.50
    ks = np.arange(-QMAX, QMAX + 1, dtype=np.float64)
    probs = np.zeros(N_SYM, dtype=np.float64)
    nz = ks != 0
    w_nz = np.exp(-beta * np.abs(ks[nz]))
    probs[nz] = (1.0 - p0) * (w_nz / w_nz.sum())
    probs[QMAX] = p0
    counts = np.maximum(1, np.round(probs * (CDF_TOT - N_SYM)).astype(np.int64))
    counts[QMAX] += CDF_TOT - int(counts.sum())
    if counts[QMAX] < 1:
        counts = np.maximum(1, counts)
        counts[int(np.argmax(counts))] += CDF_TOT - int(counts.sum())
    cdf = np.zeros(N_SYM + 1, dtype=np.int64)
    cdf[1:] = np.cumsum(counts)
    assert cdf[-1] == CDF_TOT
    return cdf


def fit_best_2byte_prior(syms: np.ndarray) -> Tuple[int, int, float]:
    """Find optimal 2-byte (p0_byte, beta_byte) minimizing bit length of symbols in 0..30."""
    p0_emp = float((syms == QMAX).mean())
    nz_abs = np.abs(syms[syms != QMAX] - QMAX)
    mean_nz = float(nz_abs.mean()) if len(nz_abs) > 0 else 1.5
    beta_emp = -math.log(max(0.05, min(0.95, 1.0 - 1.0 / max(mean_nz, 1.05))))
    p0_b = int(np.clip(round((p0_emp - 0.05) / 0.90 * 255.0), 0, 255))
    beta_b = int(np.clip(round((beta_emp - 0.15) / 2.50 * 255.0), 0, 255))
    counts_emp = np.bincount(syms, minlength=N_SYM)
    best = (1e18, p0_b, beta_b)
    for dp in (-2, -1, 0, 1, 2):
        for db in (-4, -2, 0, 2, 4):
            pb = int(np.clip(p0_b + dp, 0, 255))
            bb = int(np.clip(beta_b + db, 0, 255))
            cdf = build_spike_laplace_cdf(pb, bb)
            freq = cdf[1:] - cdf[:-1]
            bits = float(-(counts_emp * np.log2(freq / CDF_TOT)).sum())
            if bits < best[0]:
                best = (bits, pb, bb)
    return best[1], best[2], best[0]


def range_encode(syms: np.ndarray, cdf: np.ndarray) -> bytes:
    """Bit-exact 30-bit interval arithmetic encoder matching src/awa_tts.cpp."""
    TOP = 1 << 30
    HALF = 1 << 29
    QTR = 1 << 28
    low = 0
    high = TOP - 1
    pending = 0
    bits: List[int] = []
    cdf_l = cdf.tolist()
    for s in syms.tolist():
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


def range_decode(data: bytes, n_syms: int, cdf: np.ndarray) -> np.ndarray:
    """Bit-exact matching arithmetic decoder."""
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
    out = np.empty(n_syms, dtype=np.int64)
    cdf_l = cdf.tolist()
    for i in range(n_syms):
        rng = high - low + 1
        scaled = ((val - low + 1) * CDF_TOT - 1) // rng
        lo, hi = 0, N_SYM - 1
        while lo < hi:
            mid = (lo + hi + 1) >> 1
            if cdf_l[mid] <= scaled:
                lo = mid
            else:
                hi = mid - 1
        s = lo
        out[i] = s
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
    return out


# ---------------------------------------------------------------------------
# 24 kHz Minimum-Phase Physical Vocoder & WAV Writer (Pure NumPy)
# ---------------------------------------------------------------------------
def _minphase_cep_from_logmag(logmag: np.ndarray, n_fft: int) -> np.ndarray:
    cep_sym = np.fft.irfft(np.clip(logmag, -14.0, 6.0), n=n_fft, axis=1)
    cep_mp = np.zeros_like(cep_sym)
    cep_mp[:, 0] = cep_sym[:, 0]
    cep_mp[:, 1 : n_fft // 2] = 2.0 * cep_sym[:, 1 : n_fft // 2]
    cep_mp[:, n_fft // 2] = cep_sym[:, n_fft // 2]
    return cep_mp


def _shape(src: np.ndarray, n: int, hop: int, cep_all: np.ndarray) -> np.ndarray:
    h = n // 2
    length = len(src)
    n_frames = length // hop + 3
    w = 0.5 - 0.5 * np.cos(2.0 * np.pi * np.arange(n, dtype=np.float64) / n)
    padded = np.zeros(n_frames * hop + n + h, dtype=np.float64)
    padded[h : h + length] = src
    acc = np.zeros(length + 2 * n, dtype=np.float64)
    wsum = np.zeros(length + 2 * n, dtype=np.float64)
    w2 = w * w

    idx = (np.arange(n_frames)[:, None] * hop) + np.arange(n)[None, :]
    X = np.fft.rfft(padded[idx] * w[None, :], axis=1)
    C = np.fft.rfft(cep_all[:n_frames], axis=1)
    g = np.exp(np.clip(C.real, -14.0, 6.0))
    H = g * (np.cos(C.imag) + 1j * np.sin(C.imag))
    Y = X * H
    Y[:, 0] = Y[:, 0].real
    Y[:, -1] = Y[:, -1].real
    y_frames = np.fft.irfft(Y, n=n, axis=1) * w[None, :]

    for j in range(n_frames):
        at = j * hop
        acc[at : at + n] += y_frames[j]
        wsum[at : at + n] += w2
    return acc[h : h + length] / np.maximum(wsum[h : h + length], 1e-12)


def level(pcm: np.ndarray, target_db: float = -18.0) -> np.ndarray:
    n = len(pcm)
    if n < 480:
        return np.clip(pcm, -0.99, 0.99).astype(np.float32)
    chunks = pcm[: (n // 480) * 480].reshape(-1, 480)
    db = 10.0 * np.log10(np.mean(chunks * chunks, axis=1) + 1e-10)
    top = float(np.max(db))
    on = db[db > top - 25.0]
    mean_db = float(np.mean(on)) if len(on) > 0 else -100.0
    g = float(np.clip(10.0 ** ((target_db - mean_db) / 20.0), 0.5, 2.5))
    out = pcm * g
    peak = float(np.max(np.abs(out)))
    if peak > 0.97:
        out = out * (0.97 / peak)
    return np.clip(out, -0.99, 0.99).astype(np.float32)


def vocode_breathy(
    logf0: np.ndarray,
    spec_h: np.ndarray,
    spec_n: np.ndarray,
    seed: Optional[int] = 0,
    ends: Optional[Tuple[int, int]] = None,
    fixed_phase: Optional[np.ndarray] = None,
) -> np.ndarray:
    """Synthesize 24 kHz float32 waveform from (logf0 [T], spec_h [T, 257], spec_n [T, 129])."""
    logf0 = np.asarray(logf0, dtype=np.float64)
    spec_h = np.asarray(spec_h, dtype=np.float64)
    spec_n = np.asarray(spec_n, dtype=np.float64)
    t_all = len(logf0)
    if t_all == 0:
        return np.zeros(0, dtype=np.float32)

    f0_log = np.log(np.clip(200.0 * np.exp(logf0), 50.0, 1100.0))
    f0_next = np.concatenate([f0_log[1:], f0_log[-1:]])
    frac = np.arange(HOP, dtype=np.float64)[None, :] / HOP
    f_inst = np.exp(f0_log[:, None] + (f0_next - f0_log)[:, None] * frac).reshape(-1)

    phase = np.cumsum(f_inst / SR)
    phase -= np.floor(phase)
    th = 2.0 * np.pi * phase
    h = np.maximum(0.47 * SR / f_inst, 1.0)
    n_harm = np.floor(h)
    d = 2.0 * np.sin(th / 2.0)
    s = np.where(
        np.abs(d) < 1e-6,
        n_harm,
        np.sin((n_harm + 0.5) * th) / np.where(np.abs(d) < 1e-6, 1.0, d) - 0.5,
    )
    pulse = (s + (h - n_harm) * np.cos((n_harm + 1.0) * th)) * np.sqrt(2.0 / h)

    n_harm_frames = len(pulse) // 128 + 3
    j_idx = np.arange(n_harm_frames)
    s_idx = np.minimum(j_idx, 2 * t_all - 1)
    p_idx = s_idx >> 1
    q_idx = np.minimum((s_idx + 1) >> 1, t_all - 1)
    cep_h = _minphase_cep_from_logmag(0.5 * (spec_h[p_idx] + spec_h[q_idx]), N_FFT_H)
    if fixed_phase is not None:
        fp = np.asarray(fixed_phase, dtype=np.float64)
        for i in range(len(fp)):
            val = fp[i] / (1.0 + (i + 1) / 4.0)
            cep_h[:, 1 + i] -= val
            cep_h[:, N_FFT_H - 1 - i] += val
    out = _shape(pulse, N_FFT_H, 128, cep_h)

    if seed is not None:
        rng = np.random.default_rng(seed)
        noise_src = rng.standard_normal(t_all * HOP)
        n_noise_frames = len(noise_src) // 64 + 3
        jn = np.arange(n_noise_frames)
        pn = np.minimum(jn, 4 * t_all - 1) >> 2
        cep_n = _minphase_cep_from_logmag(spec_n[pn], N_FFT_N)
        out = out + _shape(noise_src, N_FFT_N, 64, cep_n)

    if ends is not None:
        n_samp = float(len(out))
        a = max(ends[0] * HOP / 4.0, 1.0)
        b = max(ends[1] * HOP / 4.0, 1.0)
        idx = np.arange(len(out), dtype=np.float64)
        fade_in = 0.5 - 0.5 * np.cos(np.pi * np.clip((idx - a) / a, 0.0, 1.0))
        fade_out = 0.5 - 0.5 * np.cos(np.pi * np.clip((n_samp - b - idx) / b, 0.0, 1.0))
        out = out * fade_in * fade_out

    return level(out.astype(np.float32))


def write_wav(path: str, pcm: np.ndarray, sr: int = 24000) -> None:
    pcm16 = (np.clip(pcm, -1.0, 1.0) * 32767.0).astype("<i2").tobytes()
    with open(path, "wb") as f:
        f.write(b"RIFF")
        f.write(struct.pack("<I", 36 + len(pcm16)))
        f.write(b"WAVEfmt ")
        f.write(struct.pack("<IHHIIHH", 16, 1, 1, sr, sr * 2, 2, 16))
        f.write(b"data")
        f.write(struct.pack("<I", len(pcm16)))
        f.write(pcm16)


# ---------------------------------------------------------------------------
# PyTorch Quantization, Layers, Cache & Acoustic Loss
# ---------------------------------------------------------------------------
def rn(x):
    return x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + 1.2e-7)


def make_mel_dct_basis(n_bins: int, n_coeffs: int, device, sr: float = SR):
    """Zero-byte Mel-warped cosine basis (n_coeffs, n_bins)."""
    hz = torch.linspace(0.0, sr / 2.0, n_bins, device=device, dtype=torch.float32)
    mel = torch.log1p(hz / 700.0)
    theta_mel = (mel / mel[-1]) * math.pi
    k = torch.arange(n_coeffs, device=device, dtype=torch.float32)[:, None]
    return torch.cos(k * theta_mel[None, :])


def project_to_mcep(spec, B, w_mel):
    """Weighted least-squares projection of log-spectrum (..., F) onto Mel-DCT basis B (C, F)."""
    BW = B * w_mel[None, :]
    G = BW @ B.T + 1e-6 * torch.eye(B.shape[0], device=B.device)
    rhs = spec @ BW.T
    return torch.linalg.solve(G, rhs.transpose(-1, -2)).transpose(-1, -2)


def build_exp_kernels(tau_fwd, tau_bwd, half_k: int = 5):
    """Asymmetric exponential smoothing kernel (C, 1, 2*half_k+1) for macro F0 continuity."""
    tf = F.softplus(tau_fwd).clamp(0.15, 5.0)[:, None]
    tb = F.softplus(tau_bwd).clamp(0.15, 5.0)[:, None]
    t_neg = torch.arange(half_k, 0, -1, device=tau_fwd.device, dtype=tau_fwd.dtype)[None, :]
    t_pos = torch.arange(1, half_k + 1, device=tau_fwd.device, dtype=tau_fwd.dtype)[None, :]
    kern = torch.cat([torch.exp(-t_neg / tf), torch.ones_like(tf), torch.exp(-t_pos / tb)], dim=-1)
    kern = kern / kern.sum(dim=-1, keepdim=True)
    return kern.unsqueeze(1)


def q_i8_ste(w, use_qat: bool):
    if not use_qat:
        return w
    sc = w.abs().amax().clamp_min(1e-5) / 127.0
    return w + (torch.clamp(torch.round(w / sc), -127.0, 127.0) * sc - w).detach()


def pack_i8(t) -> bytes:
    a = t.detach().float().cpu().numpy()
    sc = float(max(np.abs(a).max(), 1e-5) / 127.0)
    return np.array([sc], dtype="<f2").tobytes() + np.clip(np.round(a / sc), -127, 127).astype(np.int8).tobytes()


def unpack_i8(data: bytes, off: int, shape):
    cnt = math.prod(shape)
    s = float(np.frombuffer(data, dtype="<f2", count=1, offset=off)[0])
    a = np.frombuffer(data, dtype=np.int8, count=cnt, offset=off + 2).astype(np.float32) * s
    return torch.from_numpy(a.reshape(shape).copy()), off + 2 + cnt


def pack_i4_phase(t) -> bytes:
    """Pack 12 floats into 2 B f16 scale + 6 B signed 4-bit nibbles (-7..+7) = 8 B total."""
    v = t.detach().float().cpu().numpy().ravel()[:N_PHASE_12]
    sc = float(np.max(np.abs(v)) / 7.0) if np.max(np.abs(v)) > 1e-8 else 1e-4
    q = np.clip(np.round(v / sc), -7, 7).astype(np.int32)
    packed = bytearray(N_PHASE_12 // 2)
    for i in range(0, N_PHASE_12, 2):
        packed[i // 2] = (int(q[i] + 8) & 0x0F) | ((int(q[i + 1] + 8) & 0x0F) << 4)
    return np.array([sc], dtype="<f2").tobytes() + bytes(packed)


def unpack_i4_phase(data: bytes, at: int):
    sc = float(np.frombuffer(data, dtype="<f2", count=1, offset=at)[0])
    at += 2
    out = np.zeros(N_PHASE_12, dtype=np.float32)
    for i in range(0, N_PHASE_12, 2):
        b = data[at + i // 2]
        out[i] = ((b & 0x0F) - 8) * sc
        out[i + 1] = (((b >> 4) & 0x0F) - 8) * sc
    at += N_PHASE_12 // 2
    return torch.from_numpy(out), at


def rd_quant_noclip(w, log_step, use_qat: bool, log_p0, log_beta, freeze_mask=None):
    """5-bit RD STE quantizer with always-learnable log_step + anti-saturation penalty (sat15 = 0)."""
    if not use_qat:
        z = w.new_zeros(())
        return w, z, z

    q_log = torch.clamp(torch.round(log_step / LOG_STEP_B), -127.0, 127.0)
    q_log_st = log_step / LOG_STEP_B + (q_log - log_step / LOG_STEP_B).detach()
    s = torch.exp(q_log_st * LOG_STEP_B)

    u = w / s
    if freeze_mask is not None:
        u_eff = u * freeze_mask
        sat_pen = F.relu(u_eff.abs() - 13.0).pow(2).sum()
        q_int = torch.clamp(torch.round(u_eff), -float(QMAX), float(QMAX)) * freeze_mask
        u_st = u_eff + (q_int - u_eff).detach()
        return u_st * s, u_eff.abs().sum(), sat_pen

    sat_pen = F.relu(u.abs() - 13.0).pow(2).sum()
    q_int = torch.clamp(torch.round(u), -float(QMAX), float(QMAX))
    u_st = u + (q_int - u).detach()
    w_q = u_st * s

    p0 = torch.sigmoid(log_p0).clamp(0.05, 0.95)
    beta = F.softplus(log_beta).clamp(0.15, 2.65)
    au = u.abs()
    z_nz = 2.0 * torch.exp(-beta) * (1.0 - torch.exp(-beta * QMAX)) / (1.0 - torch.exp(-beta)).clamp_min(1e-5)
    p_zero_bump = p0 * torch.exp(-8.0 * au.clamp(max=4.0).pow(2))
    p_lap = (1.0 - p0) * torch.exp(-beta * au.clamp(min=0.5, max=25.0)) / z_nz
    bits = -torch.log2((p_zero_bump + p_lap).clamp_min(1e-12)).sum()
    return w_q, bits, sat_pen


class StratifiedAcousticCache:
    """Loads a pre-extracted acoustic cache (.pt) with stratified validation split and Mel-DCT projection.

    Expected `.pt` dictionary keys:
      - ids     : int64/int16 [N_phon]       phoneme IDs (0..55, layout ja-l1-1)
      - pit     : int64/int8  [N_phon]       pitch accent flags (0..3)
      - d       : int64/int16 [N_phon]       frame durations per phoneme
      - raw     : float32/f16 [N_phon, 2]    [log1p(d), is_active_logit] duration targets
      - p_off   : int64       [N_utt + 1]    phoneme offset per utterance
      - f_off   : int64       [N_utt + 1]    frame offset per utterance
      - f0      : float32/f16 [N_frame]      log(F0_Hz / 200.0)
      - sh      : float32/f16 [N_frame, 64]  voiced Mel-64 log-magnitude spectrum (0..12 kHz)
      - sn      : float32/f16 [N_frame, 32]  noise  Mel-32 log-magnitude spectrum (0..12 kHz)
    """

    def __init__(self, path: str, ch: int, cn: int, device, n_val: int = 256):
        t0 = time.time()
        self.ch, self.cn = ch, cn
        c = torch.load(path, map_location="cpu", weights_only=False)
        self.device = device
        self.p_off = c["p_off"].numpy()
        self.f_off = c["f_off"].numpy()
        self.n_total = len(self.p_off) - 1

        n_val = min(n_val, max(1, self.n_total // 8))
        stride = max(1, self.n_total // n_val)
        self.val_idx = list(range(min(15, self.n_total - 1), self.n_total, stride))[:n_val]
        val_set = set(self.val_idx)
        self.train_idx = [u for u in range(self.n_total) if u not in val_set]

        self.ids = c["ids"].to(device, dtype=torch.long)
        self.raw = c["raw"].to(device)
        self.d = c["d"].to(device)
        self.f0 = c["f0"].to(device)

        ids_np = c["ids"].numpy()
        pit_np = c["pit"].numpy()
        pros_all = np.empty((len(ids_np), N_PROS_V2), dtype=np.float32)
        for u in range(self.n_total):
            p0, p1 = self.p_off[u], self.p_off[u + 1]
            pros_all[p0:p1] = compute_prosody_v2_np(ids_np[p0:p1], pit_np[p0:p1])
        self.pros = torch.from_numpy(pros_all).to(device, dtype=torch.float16)

        n_mh = c["sh"].shape[-1]
        n_mn = c["sn"].shape[-1]
        mel_h = torch.linspace(0.0, math.pi, n_mh, device=device)
        mel_n = torch.linspace(0.0, math.pi, n_mn, device=device)
        self.Bh = torch.cos(torch.arange(ch, device=device, dtype=torch.float32)[:, None] * mel_h[None, :])
        self.Bn = torch.cos(torch.arange(cn, device=device, dtype=torch.float32)[:, None] * mel_n[None, :])

        N = int(self.f_off[-1])
        zh = torch.empty((N, ch), device=device, dtype=torch.float16)
        zn = torch.empty((N, cn), device=device, dtype=torch.float16)
        wh = torch.ones(n_mh, device=device)
        wn = torch.ones(n_mn, device=device)
        for k in range(0, N, 200000):
            zh[k : k + 200000] = project_to_mcep(c["sh"][k : k + 200000].to(device).float(), self.Bh, wh).to(torch.float16)
            zn[k : k + 200000] = project_to_mcep(c["sn"][k : k + 200000].to(device).float(), self.Bn, wn).to(torch.float16)
        self.zh = zh
        self.zn = zn

        self.sh_val_map = {}
        self.sn_val_map = {}
        val_lh, val_ln = [], []
        for u in self.val_idx:
            f0_, f1_ = self.f_off[u], self.f_off[u + 1]
            sh_u = c["sh"][f0_:f1_].to(device).float()
            sn_u = c["sn"][f0_:f1_].to(device).float()
            self.sh_val_map[u] = sh_u
            self.sn_val_map[u] = sn_u
            val_lh.append(((self.zh[f0_:f1_].float() @ self.Bh - sh_u).pow(2).mean(-1).sqrt().mean().item()) * 8.686)
            val_ln.append(((self.zn[f0_:f1_].float() @ self.Bn - sn_u).pow(2).mean(-1).sqrt().mean().item()) * 8.686)
        print(
            f"Loaded cache ({self.n_total} utts, {N:,} frames, {ch}v+{cn}n Mel-DCT | "
            f"basis floor v={np.mean(val_lh):.2f}dB n={np.mean(val_ln):.2f}dB) in {time.time()-t0:.1f}s",
            flush=True,
        )

    def get_batch(self, utt_indices: List[int], include_true_spec: bool = False):
        B = len(utt_indices)
        Wp = max(int(self.p_off[u + 1] - self.p_off[u]) for u in utt_indices)
        Wf = max(int(self.f_off[u + 1] - self.f_off[u]) for u in utt_indices)
        dev = self.device

        ids = torch.zeros(B, Wp, dtype=torch.long, device=dev)
        pros = torch.zeros(B, Wp, N_PROS_V2, dtype=torch.float32, device=dev)
        raw = torch.zeros(B, Wp, 2, dtype=torch.float32, device=dev)
        d = torch.zeros(B, Wp, dtype=torch.long, device=dev)
        mask = torch.zeros(B, Wp, dtype=torch.bool, device=dev)
        f0 = torch.zeros(B, Wf, dtype=torch.float32, device=dev)
        zh = torch.zeros(B, Wf, self.ch, dtype=torch.float32, device=dev)
        zn = torch.zeros(B, Wf, self.cn, dtype=torch.float32, device=dev)
        fm = torch.zeros(B, Wf, dtype=torch.bool, device=dev)
        sh_t = torch.zeros(B, Wf, self.Bh.shape[1], dtype=torch.float32, device=dev) if include_true_spec else None
        sn_t = torch.zeros(B, Wf, self.Bn.shape[1], dtype=torch.float32, device=dev) if include_true_spec else None

        for i, u in enumerate(utt_indices):
            p0, p1 = self.p_off[u], self.p_off[u + 1]
            f0_, f1_ = self.f_off[u], self.f_off[u + 1]
            np_i, nf_i = p1 - p0, f1_ - f0_
            ids[i, :np_i] = self.ids[p0:p1]
            pros[i, :np_i] = self.pros[p0:p1].float()
            raw[i, :np_i] = self.raw[p0:p1].float()
            d[i, :np_i] = self.d[p0:p1].long()
            mask[i, :np_i] = True
            f0[i, :nf_i] = self.f0[f0_:f1_].float()
            zh[i, :nf_i] = self.zh[f0_:f1_].float()
            zn[i, :nf_i] = self.zn[f0_:f1_].float()
            fm[i, :nf_i] = True
            if include_true_spec:
                sh_t[i, :nf_i] = self.sh_val_map[u]
                sn_t[i, :nf_i] = self.sn_val_map[u]

        end = d.cumsum(1)
        f = torch.arange(Wf, device=dev)[None].expand(B, Wf).contiguous()
        ix = torch.searchsorted(end.contiguous(), f, right=True).clamp(max=Wp - 1)
        own = d.gather(1, ix).clamp_min(1)
        off = (f - (end.gather(1, ix) - own)).float()
        rel = (off + 0.5) / own
        x_pos = torch.stack(
            (rel, 1 - rel, torch.log1p(own.float()) / 4, torch.minimum(off, own - 1 - off).clamp(0, 8) / 8),
            -1,
        )
        return ids, pros, mask, raw, d, ix, x_pos, fm, f0, zh, zn, sh_t, sn_t


def _band_log_rms(spec, lo: int, hi: int):
    sub = spec[..., lo:hi].clamp(-14.0, 6.0)
    return 0.5 * (torch.logsumexp(2.0 * sub, dim=-1) - math.log(hi - lo))


def silky_native_loss(f0_p, zh_p, zn_p, dr, batch, Bh, Bn):
    """Perceptual acoustic loss: Mel-LSD + 5-band linear-power anti-harshness + breathiness HNR + F0/duration."""
    ids, pros, mask, raw, d, ix, x_pos, fm, f0_t, zh_t, zn_t, sh_t, sn_t = batch
    W = fm.float()
    n = W.sum().clamp_min(1.0)

    v_eng = zh_t[..., 0]
    v_peak = v_eng.masked_fill(~fm, -99.0).amax(1, keepdim=True)
    vw = ((v_eng > v_peak - 2.4) & fm).float()
    vn = vw.sum().clamp_min(1.0)
    pw = ((v_eng > v_peak - 1.2) & fm).float()
    pn = pw.sum().clamp_min(1.0)

    n_eng = zn_t[..., 0]
    bw = ((n_eng > n_eng.masked_fill(~fm, -99.0).amax(1, keepdim=True) - 3.5) & fm).float()
    bn = bw.sum().clamp_min(1.0)

    sh_p = zh_p @ Bh
    sh_ref = zh_t @ Bh
    sn_p = zn_p @ Bn
    sn_ref = zn_t @ Bn

    eh_mel = (sh_p - sh_ref).pow(2).mean(dim=-1).add(1e-5).sqrt()
    l_h_all = (eh_mel * W).sum() / n
    l_h_loud = (eh_mel * vw).sum() / vn
    l_h_peak = (eh_mel * pw).sum() / pn
    l_h_l1 = ((sh_p - sh_ref).abs().mean(dim=-1) * vw).sum() / vn

    bands_h = [(1, 14), (14, 26), (26, 36), (36, 49), (49, 64)]
    p_bands_p = [_band_log_rms(sh_p, a, b) for a, b in bands_h]
    p_bands_t = [_band_log_rms(sh_ref, a, b) for a, b in bands_h]
    l_band_pwr = sum(((bp - bt).abs() * vw).sum() / vn for bp, bt in zip(p_bands_p, p_bands_t)) / len(bands_h)
    body_p = 0.5 * (p_bands_p[1] + p_bands_p[2])
    body_t = 0.5 * (p_bands_t[1] + p_bands_t[2])
    harsh_rel_p = p_bands_p[3] - body_p
    harsh_rel_t = p_bands_t[3] - body_t
    l_harsh_rel = ((harsh_rel_p - harsh_rel_t).abs() * (vw + pw)).sum() / (vn + pn)
    l_harsh_over = (F.relu(sh_p[..., 35:] - sh_ref[..., 35:] - 0.04).mean(dim=-1) * (vw + pw)).sum() / (vn + pn)

    w2 = fm[:, 1:].float() * fm[:, :-1].float()
    n2 = w2.sum().clamp_min(1.0)
    ref_jump = (sh_ref[:, 1:] - sh_ref[:, :-1]).abs().mean(dim=-1)
    atk_w = w2 * (ref_jump > 0.35).float()
    an = atk_w.sum().clamp_min(1.0)
    l_atk_h = (eh_mel[:, 1:] * atk_w).sum() / an
    dh_dt = (sh_p[:, 1:] - sh_p[:, :-1]) - (sh_ref[:, 1:] - sh_ref[:, :-1])
    dn_dt = (sn_p[:, 1:] - sn_p[:, :-1]) - (sn_ref[:, 1:] - sn_ref[:, :-1])
    l_flux = (dh_dt.pow(2).mean(dim=-1).add(1e-5).sqrt() * w2).sum() / n2
    l_n_flux = (dn_dt.pow(2).mean(dim=-1).add(1e-5).sqrt() * w2).sum() / n2

    en_mel = (sn_p - sn_ref).pow(2).mean(dim=-1).add(1e-5).sqrt()
    l_n_all = (en_mel * W).sum() / n
    l_n_breathy = (en_mel * bw).sum() / bn
    l_n_loud_v = (en_mel * vw).sum() / vn
    l_n_atk = (en_mel[:, 1:] * atk_w).sum() / an
    l_n_hi = ((sn_p[..., 18:] - sn_ref[..., 18:]).abs().mean(dim=-1) * (bw + vw)).sum() / (bn + vn)

    br_pwr_p = _band_log_rms(sn_p, 16, 32)
    br_pwr_t = _band_log_rms(sn_ref, 16, 32)
    l_br_pwr = ((br_pwr_p - br_pwr_t).abs() * (vw + bw)).sum() / (vn + bn)
    l_hnr_pwr = (((br_pwr_p - body_p) - (br_pwr_t - body_t)).abs() * (vw + pw)).sum() / (vn + pn)

    tilt_p = sn_p[..., 18:].mean(dim=-1) - sn_p[..., :18].mean(dim=-1)
    tilt_t = sn_ref[..., 18:].mean(dim=-1) - sn_ref[..., :18].mean(dim=-1)
    l_n_tilt = ((tilt_p - tilt_t).abs() * (bw + 0.6 * vw)).sum() / (bn + 0.6 * vn)
    lo_static = (F.relu(sn_p[..., :18] - sn_ref[..., :18] - 0.08).mean(dim=-1) * W).sum() / n

    df0 = f0_p - f0_t
    l_f0_loud = (df0.abs() * vw).sum() / vn
    l_f0_peak = (df0.abs() * pw).sum() / pn
    l_f0_l2 = (df0.pow(2) * vw).sum() / vn
    l_f0_d1 = ((df0[:, 1:] - df0[:, :-1]).abs() * vw[:, 1:] * vw[:, :-1]).sum() / vn
    l_f0_d4 = ((df0[:, 4:] - df0[:, :-4]).abs() * vw[:, 4:] * vw[:, :-4]).sum() / vn

    need = (mask & (d > 0)).float()
    M = mask.float()
    l_dur = ((dr[..., 0] - raw[..., 0]).abs() * need).sum() / need.sum().clamp_min(1.0)
    l_on = (
        F.binary_cross_entropy_with_logits(dr[..., 1], raw[..., 1].sigmoid(), reduction="none") * M
    ).sum() / M.sum().clamp_min(1.0)

    total = (
        1.5 * l_h_all + 2.2 * l_h_loud + 2.0 * l_h_peak + 1.0 * l_h_l1 + 1.4 * l_atk_h + 0.6 * l_flux
        + 3.0 * l_band_pwr + 2.5 * l_harsh_rel + 2.5 * l_harsh_over
        + 1.8 * l_n_all + 3.6 * l_n_breathy + 1.6 * l_n_loud_v + 1.2 * l_n_atk + 1.5 * l_n_hi + 0.5 * l_n_flux
        + 2.5 * l_br_pwr + 2.0 * l_hnr_pwr + 2.2 * l_n_tilt + 2.5 * lo_static
        + 12.0 * l_f0_loud + 8.0 * l_f0_peak + 18.0 * l_f0_l2 + 10.0 * (l_f0_d1 + l_f0_d4)
        + 3.5 * l_dur + 0.5 * l_on
    )

    if sh_t is not None:
        true_h_all = ((sh_p - sh_t).pow(2).mean(dim=-1).add(1e-5).sqrt() * W).sum().item() / n.item() * 8.686
        true_h_loud = ((sh_p - sh_t).pow(2).mean(dim=-1).add(1e-5).sqrt() * vw).sum().item() / vn.item() * 8.686
        true_h_peak = ((sh_p - sh_t).pow(2).mean(dim=-1).add(1e-5).sqrt() * pw).sum().item() / pn.item() * 8.686
        true_n = ((sn_p - sn_t).pow(2).mean(dim=-1).add(1e-5).sqrt() * W).sum().item() / n.item() * 8.686
        true_n_br = ((sn_p - sn_t).pow(2).mean(dim=-1).add(1e-5).sqrt() * bw).sum().item() / bn.item() * 8.686
        f0_bias_c = ((f0_p - f0_t) * vw).sum().item() / vn.item() * 1200 / math.log(2)
        harsh_db = ((harsh_rel_p - harsh_rel_t) * pw).sum().item() / pn.item() * 8.686
        return total, (
            true_h_all, true_h_loud, true_h_peak, true_n, true_n_br,
            l_f0_loud.item() * 1200 / math.log(2), f0_bias_c, l_dur.item(), harsh_db,
        )
    return total, None


def calibrate_f0_bias(model, cal_batches) -> None:
    """Zero-cost voiced-frame F0 bias calibration before exporting binary weights."""
    with torch.no_grad():
        errs = []
        for batch in cal_batches:
            ids, pros, mask, raw, d, ix, x_pos, fm, f0_t, zh_t = batch[:10]
            f0_p, _, _, _, _, _ = model.forward_batch(ids, pros, mask.float(), ix, x_pos, fm)
            v_eng = zh_t[..., 0]
            vw = (v_eng > v_eng.masked_fill(~fm, -99.0).amax(1, keepdim=True) - 2.4) & fm
            if vw.any():
                errs.append((f0_t[vw] - f0_p[vw]).mean().item())
        if errs:
            model.f0_bias.data.add_(float(np.mean(errs)))


# ---------------------------------------------------------------------------
# A26 (252 B) Physics-First + 4 B VTLN + Markov 2-Context CABAC Helpers
# ---------------------------------------------------------------------------
def build_ortho_input_basis(in_dim: int, out_dim: int) -> np.ndarray:
    """0-byte deterministic DCT-style orthogonal projection (in_dim, out_dim)."""
    i = np.arange(in_dim, dtype=np.float64)[:, None]
    j = np.arange(out_dim, dtype=np.float64)[None, :]
    M = np.cos(math.pi * (i + 0.5) * (j + 0.5) / float(in_dim)) * math.sqrt(2.0 / float(in_dim))
    return M.astype(np.float32)


def build_fixed_bi_ema_dw(D: int) -> np.ndarray:
    """0-byte multi-scale bidirectional EMA + Gaussian + 1st/2nd temporal derivative kernels (D, 1, 7)."""
    templates = [
        [0.00, 0.00, 0.00, 0.55, 0.27, 0.12, 0.06],
        [0.06, 0.12, 0.27, 0.55, 0.00, 0.00, 0.00],
        [0.00, 0.00, 0.00, 0.36, 0.28, 0.21, 0.15],
        [0.15, 0.21, 0.28, 0.36, 0.00, 0.00, 0.00],
        [0.05, 0.12, 0.21, 0.24, 0.21, 0.12, 0.05],
        [0.00, 0.00, -0.50, 0.00, 0.50, 0.00, 0.00],
        [0.00, 0.00, -0.35, 0.70, -0.35, 0.00, 0.00],
        [0.00, 0.00, 0.20, 0.60, 0.20, 0.00, 0.00],
        [0.00, 0.00, 0.00, 0.70, 0.30, 0.00, 0.00],
        [0.00, 0.00, 0.30, 0.70, 0.00, 0.00, 0.00],
        [-0.25, -0.25, 0.00, 0.00, 0.00, 0.25, 0.25],
        [0.02, 0.08, 0.20, 0.40, 0.20, 0.08, 0.02],
    ]
    dw = np.zeros((D, 1, 7), dtype=np.float32)
    for d in range(D):
        dw[d, 0, :] = templates[d % len(templates)]
    return dw


def build_dw_3basis() -> np.ndarray:
    return np.array([
        [0.00, 0.00, 0.00, 0.35, 0.30, 0.20, 0.15],
        [0.15, 0.20, 0.30, 0.35, 0.00, 0.00, 0.00],
        [0.00, -0.25, -0.25, 0.00, 0.25, 0.25, 0.00],
    ], dtype=np.float32)


def build_phoneme_spring_class() -> np.ndarray:
    cls = np.zeros((VOCAB, 3), dtype=np.float32)
    smooth_ids = {8, 9, 10, 11, 12, 24, 28, 29, 30, 31, 35, 45, 46, 47}
    sharp_ids = {18, 19, 22, 23, 26, 27, 33, 36, 38, 39, 40, 41, 43, 44, 49, 50, 51, 52}
    for i in range(VOCAB):
        if i in smooth_ids:
            cls[i, 0] = 1.0
        elif i in sharp_ids:
            cls[i, 2] = 1.0
        else:
            cls[i, 1] = 1.0
    return cls


def adaptive_spring_coart(x: torch.Tensor, cls_w: torch.Tensor) -> torch.Tensor:
    xp = F.pad(x, (0, 0, 2, 2), mode="replicate")
    T = x.shape[1]
    x_m2, x_m1, x_0, x_p1, x_p2 = xp[:, 0:T], xp[:, 1:T + 1], xp[:, 2:T + 2], xp[:, 3:T + 3], xp[:, 4:T + 4]
    y_sm = 0.12 * (x_m2 + x_p2) + 0.23 * (x_m1 + x_p1) + 0.30 * x_0
    y_md = 0.06 * (x_m2 + x_p2) + 0.18 * (x_m1 + x_p1) + 0.52 * x_0
    y_sh = 0.02 * (x_m2 + x_p2) + 0.10 * (x_m1 + x_p1) + 0.76 * x_0
    return cls_w[..., 0:1] * y_sm + cls_w[..., 1:2] * y_md + cls_w[..., 2:3] * y_sh


def apply_vtln_4b(
    prior_56xF: torch.Tensor, warp: torch.Tensor, tilt: torch.Tensor,
    curve: torch.Tensor, fq: torch.Tensor,
    u_grid: torch.Tensor, sin_u: torch.Tensor, tilt_grid: torch.Tensor, curv_grid: torch.Tensor,
) -> torch.Tensor:
    F_bins = prior_56xF.shape[-1]
    u = (u_grid + float(F_bins - 1) * warp * sin_u).clamp(0.0, float(F_bins - 1) - 1e-4)
    i0 = u.long()
    i1 = (i0 + 1).clamp(max=F_bins - 1)
    fr = (u - i0.float()).unsqueeze(0)
    warped = prior_56xF[:, i0] * (1.0 - fr) + prior_56xF[:, i1] * fr
    mu_p = warped.mean(dim=-1, keepdim=True)
    shaped = mu_p + fq * (warped - mu_p)
    return shaped + tilt * tilt_grid.unsqueeze(0) + curve * curv_grid.unsqueeze(0)


def fit_2byte_glottal_phase_v2(phase12: np.ndarray) -> Tuple[int, int]:
    ks = np.arange(12, dtype=np.float64)
    decay = np.exp(-0.20 * ks)
    best = (1e18, 0, 0)
    for bi in range(16):
        b = (bi / 15.0) * (math.pi * 0.55)
        for pi in range(16):
            phi = -math.pi * 0.5 + (pi / 15.0) * math.pi
            basis = np.cos(b * ks + phi) * decay
            denom = float(np.dot(basis, basis))
            if denom < 1e-8:
                continue
            a_opt = float(np.dot(phase12, basis) / denom)
            ai = int(np.clip(round(a_opt / (8.0 / 127.0)), -127, 127))
            a = ai * (8.0 / 127.0)
            err = float(np.mean((phase12 - a * basis) ** 2))
            if err < best[0]:
                best = (err, ai, (bi & 0x0F) | ((pi & 0x0F) << 4))
    return best[1], best[2]


def unpack_2byte_glottal_phase_v2(ai: int, bp_byte: int) -> np.ndarray:
    ks = np.arange(12, dtype=np.float32)
    a = float(ai) * (8.0 / 127.0)
    b = (float(bp_byte & 0x0F) / 15.0) * (math.pi * 0.55)
    phi = -math.pi * 0.5 + (float((bp_byte >> 4) & 0x0F) / 15.0) * math.pi
    return (a * np.cos(b * ks + phi) * np.exp(-0.20 * ks)).astype(np.float32)


def pack_u8_range(val: float, lo: float, hi: float) -> int:
    return int(np.clip(round(((val - lo) / (hi - lo)) * 255.0), 0, 255))


def unpack_u8_range(b: int, lo: float, hi: float) -> float:
    return lo + (float(b) / 255.0) * (hi - lo)


def pack_u4_pair(v0: float, lo0: float, hi0: float, v1: float, lo1: float, hi1: float) -> int:
    q0 = int(np.clip(round(((v0 - lo0) / (hi0 - lo0)) * 15.0), 0, 15))
    q1 = int(np.clip(round(((v1 - lo1) / (hi1 - lo1)) * 15.0), 0, 15))
    return (q0 & 0x0F) | ((q1 & 0x0F) << 4)


def unpack_u4_pair(byte: int, lo0: float, hi0: float, lo1: float, hi1: float) -> Tuple[float, float]:
    return lo0 + (float(byte & 0x0F) / 15.0) * (hi0 - lo0), lo1 + (float((byte >> 4) & 0x0F) / 15.0) * (hi1 - lo1)


def q_ste_range(val: torch.Tensor, lo: float, hi: float, levels: float = 255.0) -> torch.Tensor:
    u = ((val.clamp(lo, hi) - lo) / (hi - lo)) * levels
    uq = u + (torch.round(u) - u).detach()
    return lo + (uq / levels) * (hi - lo)


def range_encode_cabac(syms: np.ndarray, cdf0: np.ndarray, cdf1: np.ndarray) -> bytes:
    TOP, HALF, QTR = 1 << 30, 1 << 29, 1 << 28
    low, high, pending = 0, TOP - 1, 0
    bits = []
    prev_nz = 0
    for s in syms.tolist():
        cdf = cdf1 if prev_nz else cdf0
        rng = high - low + 1
        high = low + (rng * int(cdf[s + 1])) // CDF_TOT - 1
        low = low + (rng * int(cdf[s])) // CDF_TOT
        while True:
            if high < HALF:
                bits.append(0)
                if pending:
                    bits.extend([1] * pending); pending = 0
            elif low >= HALF:
                bits.append(1)
                if pending:
                    bits.extend([0] * pending); pending = 0
                low -= HALF; high -= HALF
            elif low >= QTR and high < 3 * QTR:
                pending += 1; low -= QTR; high -= QTR
            else:
                break
            low <<= 1
            high = (high << 1) | 1
        prev_nz = 1 if s != QMAX else 0
    pending += 1
    if low < QTR:
        bits.append(0); bits.extend([1] * pending)
    else:
        bits.append(1); bits.extend([0] * pending)
    pad = (-len(bits)) & 7
    if pad:
        bits.extend([0] * pad)
    arr = np.array(bits, dtype=np.uint8).reshape(-1, 8)
    return (arr @ (1 << np.arange(7, -1, -1, dtype=np.uint8))).astype(np.uint8).tobytes()


def range_decode_cabac(data: bytes, n_syms: int, cdf0: np.ndarray, cdf1: np.ndarray) -> np.ndarray:
    TOP, HALF, QTR = 1 << 30, 1 << 29, 1 << 28
    nbits = len(data) * 8
    bit_i = 0

    def next_bit():
        nonlocal bit_i
        if bit_i < nbits:
            b = (data[bit_i >> 3] >> (7 - (bit_i & 7))) & 1
            bit_i += 1
            return b
        return 0

    val = 0
    for _ in range(30):
        val = (val << 1) | next_bit()
    low, high = 0, TOP - 1
    out = np.empty(n_syms, dtype=np.int64)
    prev_nz = 0
    for i in range(n_syms):
        cdf = cdf1 if prev_nz else cdf0
        rng = high - low + 1
        scaled = ((val - low + 1) * CDF_TOT - 1) // rng
        lo_s, hi_s = 0, N_SYM
        while lo_s + 1 < hi_s:
            mid = (lo_s + hi_s) >> 1
            if int(cdf[mid]) <= scaled:
                lo_s = mid
            else:
                hi_s = mid
        s = lo_s
        out[i] = s
        high = low + (rng * int(cdf[s + 1])) // CDF_TOT - 1
        low = low + (rng * int(cdf[s])) // CDF_TOT
        while True:
            if high < HALF:
                pass
            elif low >= HALF:
                val -= HALF; low -= HALF; high -= HALF
            elif low >= QTR and high < 3 * QTR:
                val -= QTR; low -= QTR; high -= QTR
            else:
                break
            low <<= 1
            high = (high << 1) | 1
            val = (val << 1) | next_bit()
        prev_nz = 1 if s != QMAX else 0
    return out


def fit_cabac_4byte_prior(syms: np.ndarray):
    prev_nz = np.zeros(len(syms), dtype=bool)
    if len(syms) > 1:
        prev_nz[1:] = (syms[:-1] != QMAX)
    s_c0 = syms[~prev_nz]
    s_c1 = syms[prev_nz]
    p0_0, b_0, bits0 = fit_best_2byte_prior(s_c0) if len(s_c0) > 0 else (200, 128, 0.0)
    p0_1, b_1, bits1 = fit_best_2byte_prior(s_c1) if len(s_c1) > 0 else (100, 128, 0.0)
    return (p0_0, b_0, p0_1, b_1), bits0 + bits1


def rd_quant_cabac(
    w: torch.Tensor, s: torch.Tensor, lp0_0, lb_0, lp0_1, lb_1, col_major: bool = False
) -> Tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    u = w / s
    sat = F.relu(u.abs() - 13.8).pow(2).sum()
    u_c = torch.clamp(u, -float(QMAX), float(QMAX))
    q_int = u_c + (torch.round(u_c) - u_c).detach()
    w_q = q_int * s

    u_ord = (u_c.T if (col_major and u_c.ndim == 2) else u_c).abs().reshape(-1)
    q_nz = torch.sigmoid(6.0 * (u_ord - 0.5))
    q_prev = F.pad(q_nz[:-1], (1, 0), value=0.0)

    def ctx_bits(lp0, lb):
        p0 = 0.05 + 0.90 * torch.sigmoid(lp0)
        beta = 0.15 + 2.50 * torch.sigmoid(lb)
        norm_z = 2.0 * (torch.exp(-beta) - torch.exp(-beta * (QMAX + 1))) / (1.0 - torch.exp(-beta)).clamp_min(1e-5)
        b_zero = -torch.log2(p0.clamp_min(1e-5))
        b_nz = -torch.log2(((1.0 - p0) / norm_z.clamp_min(1e-5)).clamp_min(1e-6)) + (beta / math.log(2.0)) * u_ord.clamp_min(1.0)
        return (1.0 - q_nz) * b_zero + q_nz * b_nz

    bits = ((1.0 - q_prev) * ctx_bits(lp0_0, lb_0) + q_prev * ctx_bits(lp0_1, lb_1)).sum()
    return w_q, bits, sat
