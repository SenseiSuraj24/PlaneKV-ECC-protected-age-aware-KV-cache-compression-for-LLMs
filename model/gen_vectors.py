"""Generate tb/vectors.vh: a randomized directed-random scenario with expected results
computed by the bit-exact reference model."""
import random, sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
import planekv_model as M

seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
nops = int(sys.argv[2]) if len(sys.argv) > 2 else 700
out  = sys.argv[3] if len(sys.argv) > 3 else os.path.join(os.path.dirname(__file__), '..', 'tb', 'vectors.vh')
rnd = random.Random(seed); nrng = np.random.default_rng(seed)
S = M.System()
info = {}                                   # id -> list of plane index per raw word
lines = []
ops = dict(write=0, read=0, free=0, inject=0, miss=0, drop0=0, st_corr=0, st_degr=0, st_unc=0, poolB=0)

def hex256(tile):
    return "256'h" + "".join("%04x" % tile[t] for t in range(15, -1, -1))

def mk_tile():
    k = rnd.random()
    if k < 0.25:                            # key-like: clustered exponents, noisy mantissa
        mu = nrng.normal(0, 3); sd = abs(mu) * nrng.uniform(0.02, 0.4) + 1e-3
        x = (mu + sd * nrng.normal(size=16)).astype(np.float32)
        t = [int(v) for v in M.f32_to_bf16(x)]
    elif k < 0.55:                          # demoted key-like (low planes zero)
        mu = nrng.normal(0, 3); sd = abs(mu) * 0.2 + 1e-3
        x = (mu + sd * nrng.normal(size=16)).astype(np.float32)
        P = rnd.choice([8, 10, 12])
        m = (0xFFFF << (16 - P)) & 0xFFFF
        t = [int(v) & m for v in M.f32_to_bf16(x)]
    elif k < 0.65:
        t = [rnd.getrandbits(16) for _ in range(16)]
    elif k < 0.75:
        t = [0] * 16
    elif k < 0.83:
        v = rnd.getrandbits(16); t = [v] * 16
    elif k < 0.90:
        t = [0xFFFF] * 16
    else:                                    # a few raw planes only
        base = rnd.getrandbits(16) & 0xFF00
        t = [base | (rnd.getrandbits(2) << rnd.randrange(0, 6)) for _ in range(16)]
    return t

def emit(s): lines.append(s)

def raw_planes(tile):
    cm, cv, raw = M.classify(M.tile_to_planes(tile))
    return [p for p in range(15, -1, -1) if not (cm >> p) & 1]

def do_write(tid):
    t = mk_tile()
    ok = S.write(tid, t)
    ops['write'] += 1
    emit("    do_write(3'd%d, %s);" % (tid, hex256(t)))
    if ok:
        info[tid] = raw_planes(t); ops['poolB'] += int(S.meta[tid][0])
    else:
        info.pop(tid, None); ops['drop0'] += 1

def do_read(tid):
    live=[i for i,m in enumerate(S.meta) if m is not None]
    if live and rnd.random()<0.85: tid=rnd.choice(live)
    age = rnd.randrange(8); cmd = rnd.choice([0, 0, 0, 1, 2])
    r = S.read(tid, age, cmd)
    if cmd == 2:
        ops['free'] += 1; info.pop(tid, None)
        emit("    do_read(3'd%d, 3'd%d, 2'd2, 256'h0, 4'h0);" % (tid, age))
    else:
        tile, st = r
        ops['read'] += 1
        if st & 8: ops['miss'] += 1
        ops['st_corr'] += st & 1; ops['st_degr'] += (st >> 1) & 1; ops['st_unc'] += (st >> 2) & 1
        if cmd == 1: info.pop(tid, None)
        emit("    do_read(3'd%d, 3'd%d, 2'd%d, %s, 4'h%x);" % (tid, age, cmd, hex256(tile), st))

def do_inject():
    live = [i for i, m in enumerate(S.meta) if m is not None]
    if not live: return
    tid = rnd.choice(live); isB, idx, base, nraw = S.meta[tid]
    pl = info.get(tid, [])
    kind = rnd.choice(['single', 'single', 'dlow', 'dhigh'])
    word = None
    if kind == 'single':
        word = rnd.randrange(0, 2 + nraw); mask = 1 << rnd.randrange(22)
    else:
        want = (lambda p: p < M.LOW_TH) if kind == 'dlow' else (lambda p: p >= M.LOW_TH)
        cands = [2 + i for i, p in enumerate(pl) if want(p)]
        if kind == 'dhigh': cands += [0, 1]
        if not cands: return
        word = rnd.choice(cands)
        a, b = rnd.sample(range(22), 2); mask = (1 << a) | (1 << b)
    addr = base + word
    S.inject(addr, mask); ops['inject'] += 1
    emit("    do_inject(7'd%d, 22'h%06x);" % (addr, mask))

counter_regs = [(0x08,'wr'),(0x0C,'rd'),(0x10,'drop'),(0x14,'bytes_stored'),(0x18,'bytes_read'),
                (0x1C,'corr'),(0x20,'degr'),(0x24,'unc')]
def check_counters():
    for a, k in counter_regs:
        emit("    csr_rd_chk(6'h%02x, 32'd%d);" % (a, S.cnt[k]))

emit("    csr_rd_chk(6'h34, 32'h504B5631);")
for n in range(nops):
    r = rnd.random()
    if r < 0.38: do_write(rnd.randrange(8))
    elif r < 0.78: do_read(rnd.randrange(8))
    elif r < 0.90: do_inject()
    elif r < 0.94:
        S.policy_sel ^= 1; emit("    csr_wr(6'h00, 32'd%d);" % (S.policy_sel << 1))
    elif r < 0.96:
        for k in S.cnt: S.cnt[k] = 0
        emit("    csr_wr(6'h00, 32'd%d);" % (1 | (S.policy_sel << 1)))
        emit("    csr_wr(6'h00, 32'd%d);" % (S.policy_sel << 1))
    else:
        check_counters()
check_counters()
emit('    $display("VECTORS DONE: writes=%d reads=%d frees=%d injects=%d misses=%d drops=%d");' %
     (ops['write'], ops['read'], ops['free'], ops['inject'], ops['miss'], ops['drop0']))
open(out, 'w').write("\n".join(lines) + "\n")
print("wrote", out, ops, "model counters:", S.cnt)
