"""PlaneKV bit-exact reference model (v1).

A tile is 16 BF16 words (one channel, 16 consecutive tokens).
Plane p (p = 15 is the sign bit, p = 0 the last mantissa bit) is a 16-bit word
whose bit t is bit p of tile word t.  A plane is "const0" (all zero), "const1"
(all one) or raw.  Stored slot = 2 header words + the raw planes, MSB plane first.
Every stored word is a 22-bit SECDED codeword (Hamming(21,16) + overall parity).
"""
import numpy as np

# ---------- BF16 helpers -------------------------------------------------
def f32_to_bf16(x):
    """float32 array -> uint16 BF16 bit patterns (round to nearest even)."""
    u = np.asarray(x, dtype=np.float32).view(np.uint32).astype(np.uint64)
    rnd = ((u >> 16) & 1) + 0x7FFF
    return ((u + rnd) >> 16).astype(np.uint16)

def bf16_to_f32(b):
    return (np.asarray(b, dtype=np.uint32) << 16).astype(np.uint32).view(np.float32)

# ---------- ECC: SECDED (22,16) ------------------------------------------
DATA_POS = [3, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 17, 18, 19, 20, 21]  # codeword positions of d0..d15

def ecc_encode(d):
    cw = [0] * 22                      # index = position (1..21), cw[0] unused
    for i, pos in enumerate(DATA_POS):
        cw[pos] = (d >> i) & 1
    for k in range(5):
        p = 1 << k
        cw[p] = sum(cw[q] for q in range(1, 22) if (q & p) and q != p) & 1
    overall = sum(cw[1:22]) & 1
    word = 0
    for pos in range(1, 22):
        word |= cw[pos] << (pos - 1)
    return word | (overall << 21)

def ecc_decode(w):
    """-> (data16, corrected, uncorrectable)"""
    cw = [0] + [(w >> (pos - 1)) & 1 for pos in range(1, 22)]
    overall = (w >> 21) & 1
    syn = 0
    for k in range(5):
        p = 1 << k
        syn |= (sum(cw[q] for q in range(1, 22) if q & p) & 1) << k
    par = (sum(cw[1:22]) + overall) & 1
    corrected = unc = 0
    if par == 1:                       # odd number of flips: assume single
        corrected = 1
        if 1 <= syn <= 21:
            cw[syn] ^= 1
        # syn == 0: the overall bit itself flipped, data is fine
        # syn > 21 cannot come from a single flip -> treat as uncorrectable
        elif syn > 21:
            corrected, unc = 0, 1
    elif syn != 0:
        unc = 1
    d = 0
    for i, pos in enumerate(DATA_POS):
        d |= cw[pos] << i
    return d, corrected, unc

# ---------- tile <-> planes ----------------------------------------------
def tile_to_planes(tile):
    """tile: 16 ints (uint16).  returns planes[0..15], planes[p] for bit p."""
    return [sum(((tile[t] >> p) & 1) << t for t in range(16)) for p in range(16)]

def planes_to_tile(planes):
    return [sum(((planes[p] >> t) & 1) << p for p in range(16)) for t in range(16)]

def classify(planes):
    cmask = cval = 0
    raw = []
    for p in range(15, -1, -1):               # MSB plane first
        w = planes[p]
        if w == 0:
            cmask |= 1 << p
        elif w == 0xFFFF:
            cmask |= 1 << p
            cval |= 1 << p
        else:
            raw.append(w)
    return cmask, cval, raw

POOL_A_RAW = 8      # slot A: 2 header + 8 raw words  = 10 words
POOL_B_RAW = 16     # slot B: 2 header + 16 raw words = 18 words

def encode_tile(tile):
    planes = tile_to_planes(tile)
    cmask, cval, raw = classify(planes)
    pool = 'A' if len(raw) <= POOL_A_RAW else 'B'
    words = [cmask, cval] + raw
    return dict(pool=pool, nraw=len(raw), cmask=cmask, cval=cval, raw=raw,
                words=[ecc_encode(w) for w in words])

def read_tile(slot_words, top_planes=16):
    """slot_words: list of 22-bit stored words (header first).  Returns
    (tile, fetched_words, corrected_count, uncorrectable_count)."""
    corr = unc = 0
    def rd(i):
        nonlocal corr, unc
        d, c, u = ecc_decode(slot_words[i]); corr += c; unc += u
        return d
    cmask, cval = rd(0), rd(1)
    fetched = 2
    planes = [0] * 16
    nxt = 2
    for p in range(15, -1, -1):
        keep = p >= 16 - top_planes
        if not keep:
            break                                  # planes below the cut read as zero
        if (cmask >> p) & 1:
            planes[p] = 0xFFFF if (cval >> p) & 1 else 0
        else:
            planes[p] = rd(nxt); fetched += 1
            nxt += 1
    return planes_to_tile(planes), fetched, corr, unc

# ---------- policy ROM ------------------------------------------------------
POLICY = {
    0: [16, 16, 16, 14, 12, 12, 10, 10],   # table 0: accuracy first
    1: [16, 14, 12, 10, 8, 8, 6, 4],       # table 1: aggressive
}


# ---------- whole-system model (mirrors the RTL bit for bit) ----------------
LOW_TH = 7          # planes p < LOW_TH are "low significance" (mantissa)
NT, NA, NB = 8, 4, 2
A_W, B_W = 2 + POOL_A_RAW, 2 + POOL_B_RAW
BASE_B = NA * A_W
SLOT_WORDS = NA * A_W + NB * B_W


class System:
    def __init__(self):
        self.mem = [0] * SLOT_WORDS
        self.meta = [None] * NT              # (isB, idx, base, nraw)
        self.freeA = [True] * NA
        self.freeB = [True] * NB
        self.policy_sel = 0
        self.cnt = dict(wr=0, rd=0, drop=0, bytes_stored=0, bytes_read=0,
                        corr=0, degr=0, unc=0)

    # -- helpers
    def _free(self, tid):
        m = self.meta[tid]
        if m is None:
            return
        isB, idx, base, nraw = m
        (self.freeB if isB else self.freeA)[idx] = True
        self.meta[tid] = None

    def write(self, tid, tile):
        self._free(tid)
        e = encode_tile(tile)
        isB = e['pool'] == 'B'
        fl = self.freeB if isB else self.freeA
        if not any(fl):
            self.cnt['drop'] += 1
            return False
        idx = fl.index(True)
        fl[idx] = False
        base = (BASE_B + idx * B_W) if isB else idx * A_W
        for i, w in enumerate(e['words']):
            self.mem[base + i] = w
        self.meta[tid] = (isB, idx, base, e['nraw'])
        self.cnt['wr'] += 1
        self.cnt['bytes_stored'] += 2 * len(e['words'])
        return True

    def read(self, tid, age, cmd):
        """cmd 0 read, 1 read+free, 2 free only.  Returns (tile, status) or None."""
        if cmd == 2:
            self._free(tid)
            return None
        m = self.meta[tid]
        if m is None:
            return [0] * 16, 0b1000
        isB, idx, base, nraw = m
        P = POLICY[self.policy_sel][age]
        status = 0
        planes = [0] * 16
        def dec(i):
            d, c, u = ecc_decode(self.mem[base + i])
            if c:
                self.cnt['corr'] += 1
            return d, c, u
        fetched = 2
        cmask, c0, u0 = dec(0)
        cval, c1, u1 = dec(1)
        status |= (1 if (c0 or c1) else 0)
        if u0 or u1:
            status |= 0b0100
            self.cnt['unc'] += int(u0) + int(u1)
        nxt = 2
        for p in range(15, 16 - P - 1, -1):
            if p < 0 or p < 16 - P:
                break
            if (cmask >> p) & 1:
                planes[p] = 0xFFFF if (cval >> p) & 1 else 0
            else:
                d, c, u = dec(nxt); nxt += 1; fetched += 1
                if c:
                    status |= 1
                if u:
                    if p < LOW_TH:
                        status |= 0b0010; self.cnt['degr'] += 1; d = 0
                    else:
                        status |= 0b0100; self.cnt['unc'] += 1
                planes[p] = d
        self.cnt['rd'] += 1
        self.cnt['bytes_read'] += 2 * fetched
        if cmd == 1:
            self._free(tid)
        return planes_to_tile(planes), status

    def inject(self, addr, mask):
        self.mem[addr] ^= (mask & 0x3FFFFF)
