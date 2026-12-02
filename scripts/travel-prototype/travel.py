"""Prototype of Sources/DeskCore/TravelDetector.swift: trigger causally, then explain the buffered velocity with a trapezoid
(rest, ramp up, cruise, ramp down, rest) plus a constant sensor bias."""
import math, sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
from common import load, soften, dot, norm, G

RAMPS = np.array([0.2, 0.5, 1.0, 1.5, 2.0, 3.0])
BIN = 0.05


class Fit:
    """Prefix sums over binned velocity for O(1) piecewise-linear template moments."""

    def __init__(self, t, v):
        self.t, self.v = t, v
        z = lambda a: np.concatenate([[0.0], np.cumsum(a)])
        self.P0, self.P1, self.P2 = z(np.ones_like(t)), z(t), z(t * t)
        self.Q0, self.Q1 = z(v), z(t * v)
        self.t0 = t[0]
        x = t - t[0]
        self.Sxx, self.Sxv, self.Svv = float(x @ x), float(x @ v), float(v @ v)

    def idx(self, time):
        return np.clip(np.searchsorted(self.t, time), 0, len(self.t))

    def _rng(self, A, a, b):
        return A[self.idx(b)] - A[self.idx(a)]

    def moments(self, s, e, r1, r2, ongoing=False):
        """Return sums T.v, T.T, T.t for trapezoid templates (vectorized)."""
        R = self._rng
        a, b = s, s + r1
        Tv = (R(self.Q1, a, b) - s * R(self.Q0, a, b)) / r1
        TT = (R(self.P2, a, b) - 2 * s * R(self.P1, a, b) + s * s * R(self.P0, a, b)) / (r1 * r1)
        Tt = (R(self.P2, a, b) - s * R(self.P1, a, b)) / r1
        c1 = e - r2 if not ongoing else self.t[-1] + 1
        Tv = Tv + R(self.Q0, b, c1); TT = TT + R(self.P0, b, c1); Tt = Tt + R(self.P1, b, c1)
        if not ongoing:
            a2, b2 = e - r2, e
            Tv = Tv + (e * R(self.Q0, a2, b2) - R(self.Q1, a2, b2)) / r2
            TT = TT + (e * e * R(self.P0, a2, b2) - 2 * e * R(self.P1, a2, b2) + R(self.P2, a2, b2)) / (r2 * r2)
            Tt = Tt + (e * R(self.P1, a2, b2) - R(self.P2, a2, b2)) / r2
        return Tv, TT, Tt

    def solve(self, Tv, TT, Tt, sumT, bmax, S):
        # Bias regressor x = max(0, t - s): the drift starts when the desk starts moving
        # (legs tilt as they extend) and persists at the new height.
        end = self.t[-1] + 1
        Tx = Tt - S * sumT
        Sxx = self._rng(self.P2, S, end) - 2 * S * self._rng(self.P1, S, end) + S * S * self._rng(self.P0, S, end)
        Sxv = self._rng(self.Q1, S, end) - S * self._rng(self.Q0, S, end)
        det = TT * Sxx - Tx * Tx
        det = np.where(np.abs(det) < 1e-12, np.nan, det)
        b = (TT * Sxv - Tx * Tv) / det
        b = np.clip(np.nan_to_num(b), -bmax, bmax)
        TTs = np.where(TT <= 1e-12, np.nan, TT)
        V = (Tv - b * Tx) / TTs
        sse = self.Svv - 2 * V * Tv - 2 * b * Sxv + V * V * TT + 2 * V * b * Tx + b * b * Sxx
        return V, b, sse

    def sumT(self, s, e, r1, r2, ongoing=False):
        R = self._rng
        a, b = s, s + r1
        st = (R(self.P1, a, b) - s * R(self.P0, a, b)) / r1
        c1 = e - r2 if not ongoing else self.t[-1] + 1
        st = st + R(self.P0, b, c1)
        if not ongoing:
            st = st + (e * R(self.P0, e - r2, e) - R(self.P1, e - r2, e)) / r2
        return st

    def step(self, starts):
        """Best pure bias step: v = b * max(0, t - s). Explains a sudden offset, not travel."""
        best = None
        end = self.t[-1] + 1
        for s0 in starts:
            xx = self._rng(self.P2, s0, end) - 2 * s0 * self._rng(self.P1, s0, end) + s0 * s0 * self._rng(self.P0, s0, end)
            xv = self._rng(self.Q1, s0, end) - s0 * self._rng(self.Q0, s0, end)
            if xx <= 1e-12: continue
            sse = self.Svv - xv * xv / xx
            if best is None or sse < best: best = sse
        return best if best is not None else self.Svv

    def null(self):
        b = self.Sxv / self.Sxx
        return self.Svv - b * self.Sxv

    def best(self, s_range, e_range, ongoing=False, bmax=0.006):
        S, E, R1, R2 = np.meshgrid(s_range, e_range if not ongoing else [0.0], RAMPS, RAMPS if not ongoing else [1.0],
                                   indexing='ij')
        S, E, R1, R2 = S.ravel(), E.ravel(), R1.ravel(), R2.ravel()
        if not ongoing:
            ok = E - S >= R1 + R2 + 1.0
        else:
            ok = self.t[-1] - S >= R1 + 0.6
        S, E, R1, R2 = S[ok], E[ok], R1[ok], R2[ok]
        if len(S) == 0: return None
        Tv, TT, Tt = self.moments(S, E, R1, R2, ongoing)
        V, b, sse = self.solve(Tv, TT, Tt, self.sumT(S, E, R1, R2, ongoing), bmax, S)
        sse = np.where(np.isnan(sse), np.inf, sse)
        k = int(np.argmin(sse))
        return dict(s=S[k], e=E[k], r1=R1[k], r2=R2[k], V=V[k], b=b[k], sse=sse[k], n=len(self.t))


class TrapezoidDetector:
    WINDOWS = (0.6, 1.5, 3.0)
    FLOOR = {0.6: 0.006, 1.5: 0.007, 3.0: 0.009}

    def __init__(self, profile=None, lid_tol=3):
        self.profile, self.lid_tol = profile, lid_tol
        self.events, self.hints = [], []
        self.sigma = {w: 0.002 for w in self.WINDOWS}
        self.last = None
        self._rest_reset(None, 4.0)

    def _rest_reset(self, t, arm):
        self.g = None; self.gn = 0; self.warm = t; self.arm = arm
        self.hist = []; self.V = 0.0; self.cand = None; self.cool = -1

    def _vat(self, t):
        lo, hi = 0, len(self.hist) - 1
        if hi < 0 or self.hist[0][0] > t: return None
        while lo < hi:
            m = (lo + hi + 1) // 2
            if self.hist[m][0] <= t: lo = m
            else: hi = m - 1
        return self.hist[lo]

    def _thr(self, w): return max(self.FLOOR[w], 5 * self.sigma[w])

    def feed(self, t, a, gyro, lid):
        if self.last is not None and (t - self.last <= 0 or t - self.last > 0.2):
            self._rest_reset(t, 4.0)
        dt = 0 if self.last is None else t - self.last
        self.last = t
        if self.warm is None: self.warm = t
        if t - self.warm < 1.0 or self.g is None:
            self.gn += 1
            self.g = list(a) if self.g is None else [self.g[i] + (a[i] - self.g[i]) / self.gn for i in range(3)]
            return
        n = norm(self.g); u = [c / n for c in self.g]
        r = (dot(a, u) - n) * G
        spin = norm(gyro) if gyro else 0.0
        self.V += r * dt
        self.hist.append((t, self.V, tuple(self.g), spin, lid, a))
        if self.cand: return self._moving(t)
        while self.hist and t - self.hist[0][0] > 5: self.hist.pop(0)
        dv = {}
        for w in self.WINDOWS:
            h = self._vat(t - w)
            dv[w] = None if h is None or t - h[0] < w * 0.9 else self.V - h[1]
        suspect = any(dv[w] is not None and abs(dv[w]) > 0.5 * self._thr(w) for w in self.WINDOWS)
        if not suspect:
            self.g = [self.g[i] + (a[i] - self.g[i]) * (1 - math.exp(-dt / 3)) for i in range(3)]
            for w in self.WINDOWS:
                if dv[w] is not None:
                    s2 = self.sigma[w] ** 2 + (dv[w] ** 2 - self.sigma[w] ** 2) * (1 - math.exp(-dt / 20))
                    self.sigma[w] = math.sqrt(max(s2, 0))
        if t < self.cool or t - self.warm < self.arm: return
        for w in self.WINDOWS:
            if dv[w] is not None and abs(dv[w]) >= self._thr(w):
                t0 = max(self.hist[0][0], t - w - 1.0)
                h0 = self._vat(t0)
                lid0 = [h[4] for h in self.hist if t0 - 0.5 <= h[0] <= t0 and h[4] is not None]
                self.cand = dict(t0=t0, trig=t, w=w, g=h0[2], lid0=lid0[len(lid0) // 2] if lid0 else None,
                                 next=t + 1.0, hinted=False, spin=0.0)
                self.hist = [h for h in self.hist if h[0] >= t0]
                return

    def _series(self):
        c = self.cand
        g = c['g']; n = norm(g); u = [x / n for x in g]
        ts = np.array([h[0] for h in self.hist])
        acc = np.array([(dot(h[5], u) - n) * G for h in self.hist])
        v = np.concatenate([[0.0], np.cumsum(acc[1:] * np.diff(ts))])
        k = ((ts - ts[0]) / BIN).astype(int)
        cnt = np.bincount(k); tb = np.bincount(k, ts) / np.maximum(cnt, 1); vb = np.bincount(k, v) / np.maximum(cnt, 1)
        m = cnt > 0
        return tb[m], vb[m]

    def _moving(self, t):
        c = self.cand
        h = self.hist[-1]
        c['spin'] = max(c['spin'], h[3])
        if c['spin'] > 18: return self._end(t, 'unrelated', 'rotation', settle=3.0)
        if c['lid0'] is not None and h[4] is not None and abs(h[4] - c['lid0']) > self.lid_tol:
            return self._end(t, 'unrelated', 'lid moved', settle=3.0)
        if t - c['t0'] > 70: return self._end(t, 'uncertain', 'timeout')
        if t < c['next']: return
        c['next'] = t + 0.25
        tb, vb = self._series()
        f = Fit(tb, vb)
        null = f.null()
        s_rng = np.arange(c['t0'], min(t - 0.8, c['trig'] + 1.5), 0.1)
        if len(s_rng) == 0: return
        on = f.best(s_rng, None, ongoing=True, bmax=0.0)
        step = f.step(np.arange(c['t0'], t - 0.5, 0.1))
        good_on = on and abs(on['V']) >= 0.010 and abs(on['b']) <= 0.02 and on['sse'] <= 0.35 * null \
            and math.sqrt(on['sse'] / on['n']) <= 0.3 * abs(on['V']) and on['sse'] <= step
        # A sudden sensor offset ramps velocity forever. Once that explains the data better than
        # a launch that levels off, drop the candidate and learn the new gravity.
        onb_early = f.best(s_rng, None, ongoing=True)
        e_early = np.arange(max(c['t0'] + 1.5, t - 4.0), t - 0.5, 0.1)
        tr_early = f.best(s_rng, e_early) if len(e_early) else None
        travel_sse = min(x['sse'] for x in (on, onb_early, tr_early) if x) if (on or onb_early or tr_early) else null
        if t - c['trig'] >= 4 and step <= 0.5 * travel_sse:
            self.events.append(('unrelated', 'offset step', dict(start=round(c['trig'], 1), at=round(t, 1))))
            self._rest_reset(t, 0.3)
            self.cool = t + 0.2
            return
        if good_on and not c['hinted'] and t - (on['s'] + on['r1']) >= 0.6:
            c['hinted'] = True; self.hints.append((t, 1 if on['V'] > 0 else -1))
        if t - c['trig'] > 6 and not c['hinted']:
            self.events.append(('unrelated', 'no cruise', dict(start=round(c['trig'], 1), at=round(t, 1))))
            if step <= travel_sse:
                # An offset explains it at least as well as travel: learn the new gravity.
                self._rest_reset(t, 0.3)
                self.cool = t + 0.2
                return
            # Otherwise keep the gravity estimate so a launch that begins now is still caught.
            self.cand = None
            self.hist = [x for x in self.hist if x[0] >= t - 5]
            return
        e_rng = np.arange(max(c['t0'] + 1.5, t - 4.0), t - 1.5, 0.1)
        if len(e_rng) == 0: return
        tr = f.best(s_rng, e_rng)
        if not tr: return
        rms = math.sqrt(max(tr['sse'], 0) / tr['n'])
        # Compare against "still travelling" with the same drift allowance. Drift alone must
        # not be mistaken for a gentle stop.
        onb = f.best(s_rng, None, ongoing=True)
        ended = tr['sse'] <= 0.5 * (onb['sse'] if onb else null) and tr['sse'] <= 0.25 * null and tr['sse'] <= 0.5 * step
        if not ended:
            return
        V, s, e = tr['V'], tr['s'], tr['e']
        dist = V * (e - s - (tr['r1'] + tr['r2']) / 2)
        ok = abs(V) >= 0.010 and abs(tr['b']) <= 0.02 and rms <= 0.3 * abs(V) and abs(dist) >= 0.08 \
            and e - s >= 2.0
        prev = c.get('last_e')
        c['last_e'] = e
        if not ok and t - c['trig'] < 65:
            return  # Not a complete trip yet. Keep listening.
        if ok and (prev is None or abs(prev - e) > 0.2):
            return  # Wait until the end of travel stays put as more rest arrives.
        if ok and self.profile:
            p = self.profile
            ok = p['speed'][0] * 0.65 <= abs(V) <= p['speed'][1] * 1.35 and 0.08 <= abs(dist) <= p['dist'][1] * 1.35
        info = dict(start=round(s, 1), dur=round(e - s, 1), speed=round(V * 1000, 1), dist=round(dist * 100, 1),
                    ramps=(tr['r1'], tr['r2']), bias_mg=round(tr['b'] / G * 1000, 2), rms=round(rms * 1000, 1))
        self._end(t, ('up' if V > 0 else 'down') if ok else 'uncertain', 'trip', info)

    def _end(self, t, kind, reason, info=None, settle=1.5):
        c = self.cand
        self.events.append((kind, reason, info or dict(start=round(c['trig'], 1), at=round(t, 1))))
        self._rest_reset(t, settle)
        self.cool = t + 0.7


def run(samples, profile=None):
    d = TrapezoidDetector(profile)
    for s in samples: d.feed(*s)
    return d


if __name__ == '__main__':
    d = run(load(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None))
    for e in d.events: print(e)
    print('hints', [(round(a, 1), b) for a, b in d.hints])
