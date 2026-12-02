"""Shared helpers for the travel detector prototype: CSV loading and soft-desk synthesis."""
import csv, math, random, sys

G = 9.80665


def load(path, lid_path=None):
    """Rows of [time, accel, gyro, lid]. Reads the optional lid_deg column, or a separate
    lid log (t_s, lid_deg) sampled on the same clock."""
    rows = list(csv.DictReader(open(path)))
    out = []
    for r in rows:
        g = None
        if r['gx_dps'] != '':
            g = (float(r['gx_dps']), float(r['gy_dps']), float(r['gz_dps']))
        lid = float(r['lid_deg']) if r.get('lid_deg') else None
        out.append([float(r['time_s']), (float(r['ax_g']), float(r['ay_g']), float(r['az_g'])), g, lid])
    if lid_path:
        lid = [(float(r['t_s']), int(r['lid_deg'])) for r in csv.DictReader(open(lid_path))]
        j = 0
        for s in out:
            while j + 1 < len(lid) and lid[j + 1][0] <= s[0]:
                j += 1
            if lid[j][0] <= s[0] + 0.05:
                s[3] = lid[j][1]
    t0 = out[0][0]
    for s in out:
        s[0] -= t0
    return out


def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def norm(a): return math.sqrt(dot(a, a))


def soften(samples, ramp=0.0, vib=1.0, speed=1.0, seed=1):
    """Spread the low-frequency vertical motion over `ramp` seconds (keeps delta-v),
    scale motor vibration by `vib`, scale travel speed by `speed`."""
    rnd = random.Random(seed)
    n = len(samples)
    g0 = [sum(s[1][i] for s in samples[:130]) / 130 for i in range(3)]
    u = [c / norm(g0) for c in g0]
    t = [s[0] for s in samples]
    dt = (t[-1] - t[0]) / (n - 1)
    res = [[s[1][i] - g0[i] for i in range(3)] for s in samples]
    vert = [dot(r, u) for r in res]
    # low-pass vertical (two-pass EMA, ~0.08 s) separates travel accel from motor vibration
    def ema(x, tau):
        a = 1 - math.exp(-dt / tau); y = []; v = x[0]
        for xi in x:
            v += (xi - v) * a; y.append(v)
        return y
    lf = ema(ema(vert, 0.06)[::-1], 0.06)[::-1]
    hf = [[res[k][i] - lf[k] * u[i] for i in range(3)] for k in range(n)]
    if ramp > 0:
        w = max(1, int(ramp / dt))
        c = [0.0]
        for x in lf: c.append(c[-1] + x)
        lf = [(c[min(n, k + w // 2)] - c[max(0, k - w // 2)]) / w for k in range(n)]
    noise = 0.0006 * math.sqrt(max(0.0, 1 - vib * vib))
    out = []
    for k, s in enumerate(samples):
        a = [g0[i] + lf[k] * speed * u[i] + hf[k][i] * vib + rnd.gauss(0, noise) for i in range(3)]
        out.append([s[0], tuple(a), s[2], s[3]])
    return out
