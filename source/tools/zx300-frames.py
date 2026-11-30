"""Read pmswipe CSVs (the NW-ZX300 scrolling harness, plan item H1, r41) and print frame numbers.

    python3 source/tools/zx300-frames.py RUN.csv [RUN2.csv ...]       per gesture, then the run
    python3 source/tools/zx300-frames.py --compare A B                  two runs side by side
    python3 source/tools/zx300-frames.py --idle RUN.csv                 the whole run as an idle run
    python3 source/tools/zx300-frames.py --selftest                     check this script on synthetic data

A or B may be a CSV path or a label (pmswipe-LABEL.csv in --dir, default "."). pmswipe
(source/targets/nw-zx300/native/pmswipe.cpp) writes the CSV on the player; pull it with adb.
Python 3 standard library only; nothing here talks to a device.

Per gesture (from its touch-down to the next one, or --window ms after the lift):
  composed fps and d186/d188 while frames are coming (IRQ 186 = one composed frame, 188 = one
  refresh, about 60.8/s; target >= 0.95), frame intervals p50/p95/max and gaps > 25 ms (a refresh
  missed), GUI and render-thread CPU ms per composed frame, Mali PP jobs per frame (d212/d186),
  cpu0 frequency at +0/+16/+33 ms after touch-down, input-to-motion latency (first move to the first
  frame whose content moved), and with --track the displacement per frame: sign reversals, CoV
  against a smoothed curve, largest jump and zero-then-jump stalls during the glide, CoV at
  constant speed during a drag.
Idle (no gestures, or --idle): GUI bursts (>= 30 ms of GUI CPU inside 50 ms), GUI %, GUI
wakeups/s (voluntary context switches), Mali PP/s, frames/s.
"""
import argparse, bisect, math, os, pathlib, statistics, sys, tempfile

sys.dont_write_bytecode = True
REFRESH_MS = 1000 / 60.8
GAP_MS = 25.0            # longer than one refresh at 16.45 ms: at least one refresh missed
BURST_WINDOW_MS, BURST_CPU_MS = 50, 30
FLAG_LOW_A, FLAG_LOW_B, FLAG_AMBIG, FLAG_SKIP, FLAG_SAME, FLAG_NOREF, FLAG_BAD, FLAG_DISAGREE = 1, 2, 4, 8, 16, 32, 64, 128
UNUSABLE = FLAG_LOW_A | FLAG_LOW_B | FLAG_AMBIG | FLAG_NOREF | FLAG_BAD | FLAG_DISAGREE


class Run:
    """One pmswipe CSV: meta (header key=value), column names and rows per kind, times in ms."""
    def __init__(self, path):
        self.path = str(path)
        self.meta, self.cols, self.rows, self.stats = {}, {}, {}, {}
        with open(path, encoding='utf-8', errors='replace') as f:
            for line in f:
                line = line.rstrip('\n')
                if not line:
                    continue
                if line.startswith('#cols,'):
                    parts = line.split(',')
                    self.cols[parts[1]] = parts[2:]
                elif line.startswith('#stats'):
                    self.stats = dict(kv.split('=', 1) for kv in line.split()[1:] if '=' in kv)
                elif line.startswith('# pmswipe'):
                    self.meta = dict(kv.split('=', 1) for kv in line.split()[2:] if '=' in kv)
                elif not line.startswith('#'):
                    kind, _, rest = line.partition(',')
                    self.rows.setdefault(kind, []).append(rest.split(','))
        if not self.meta:
            raise SystemExit(f'{path}: not a pmswipe CSV (no "# pmswipe" header)')
        self.label = self.meta.get('label', pathlib.Path(path).stem)
        self.irq = self._table('irq')
        self.thr = self._table('thr')
        self.frames = self._table('frame')
        self.inj = self._table('inj')
        self.reps = self._table('rep')
        self.events = sorted(({'t': int(r[0]) / 1000, 'g': int(r[1]), 'what': r[2], 'x2': int(r[3]),
                               'y2': int(r[4]), 'extra': int(r[5])} for r in self.rows.get('ev', [])),
                             key=lambda e: e['t'])
        self.thr_names = [c[:-4] for c in self.cols.get('thr', []) if c.endswith('_run')]
        self.irq_t = [r['t'] for r in self.irq]
        self.thr_t = [r['t'] for r in self.thr]

    def _table(self, kind):
        names = self.cols.get(kind)
        if not names:
            return []
        out = []
        for r in self.rows.get(kind, []):
            if len(r) != len(names):
                continue
            d = {n: (int(v) if v.lstrip('-').isdigit() else v) for n, v in zip(names, r)}
            d['t'] = d.pop('t_us') / 1000
            out.append(d)
        out.sort(key=lambda d: d['t'])
        return out

    @property
    def t_start(self):
        ts = [e['t'] for e in self.events if e['what'] == 'run_start'] or [r['t'] for r in self.irq[:1] + self.thr[:1]]
        return min(ts) if ts else 0.0

    @property
    def t_end(self):
        ts = [e['t'] for e in self.events if e['what'] == 'run_end'] or [r['t'] for r in self.irq[-1:] + self.thr[-1:]]
        return max(ts) if ts else 0.0

    # IRQ rows are written only when something changed: a counter holds until the next row.
    def irq_at(self, name, t):
        if not self.irq:
            return None
        i = bisect.bisect_right(self.irq_t, t) - 1
        return self.irq[max(i, 0)].get(name)

    def irq_ticks(self, name, a, b):
        """Times (ms) of the increments of one IRQ counter in [a, b); a step of n gives n ticks."""
        out, prev = [], None
        for r in self.irq:
            v = r.get(name)
            if v is None:
                return out
            if prev is not None and v > prev and a <= r['t'] < b:
                out.extend([r['t']] * (v - prev))
            prev = v
        return out

    def irq_delta(self, name, a, b):
        va, vb = self.irq_at(name, a), self.irq_at(name, b)
        return None if va is None or vb is None else vb - va

    # Thread rows come every --thr-ms: linear interpolation between them.
    def thr_at(self, col, t):
        rows = self.thr
        if not rows or col not in rows[0]:
            return None
        if t <= rows[0]['t']:
            return rows[0][col]
        if t >= rows[-1]['t']:
            return rows[-1][col]
        i = bisect.bisect_right(self.thr_t, t)
        p, q = rows[i - 1], rows[i]
        if q['t'] == p['t']:
            return q[col]
        return p[col] + (q[col] - p[col]) * (t - p['t']) / (q['t'] - p['t'])

    def thr_delta(self, col, a, b):
        va, vb = self.thr_at(col, a), self.thr_at(col, b)
        return None if va is None or vb is None else vb - va

    def thread_cols(self, role):
        """CSV run columns for a role: gui, render, pixmap, self, or qthread (all of them)."""
        if role == 'qthread':
            return [n + '_run' for n in self.thr_names if n.startswith('qthread')]
        return [role + '_run'] if role in self.thr_names else []

    def cpu_ms(self, role, a, b):
        cols = self.thread_cols(role)
        if not cols:
            return None
        ds = [self.thr_delta(c, a, b) for c in cols]
        return None if any(d is None for d in ds) else sum(ds) / 1e6

    def gestures(self):
        downs = [e for e in self.events if e['what'] == 'down']
        out = []
        for i, d in enumerate(downs):
            g = d['g']
            evs = [e for e in self.events if e['g'] == g and e['what'] in ('move', 'hold', 'up') and e['t'] >= d['t']]
            ev = {}
            for e in evs:
                ev.setdefault(e['what'], e)
            nxt = downs[i + 1]['t'] if i + 1 < len(downs) else self.t_end
            out.append({'g': g, 'down': d, 'move': ev.get('move'), 'hold': ev.get('hold'), 'up': ev.get('up'), 'next': nxt})
        return out


def pct(values, p):
    if not values:
        return None
    v = sorted(values)
    k = (len(v) - 1) * p / 100
    lo, hi = math.floor(k), math.ceil(k)
    return v[lo] + (v[hi] - v[lo]) * (k - lo)


def cov(values):
    if len(values) < 2:
        return None
    m = statistics.fmean(values)
    return statistics.pstdev(values) / abs(m) if m else None


def smooth(values, half=2):
    out = []
    for i in range(len(values)):
        w = values[max(0, i - half):i + half + 1]
        out.append(sum(w) / len(w))
    return out


def displacement_stats(ds, sign):
    """Glide numbers for usable per-frame displacements ds (px, finger-direction sign)."""
    if not ds:
        return {}
    s = [d * sign for d in ds]
    nz = [d for d in s if d]
    reversals = sum(1 for p, q in zip(nz, nz[1:]) if (p > 0) != (q > 0))
    sm = smooth(s)
    mean_sm = statistics.fmean(abs(v) for v in sm)
    resid = math.sqrt(statistics.fmean((a - b) ** 2 for a, b in zip(s, sm))) if len(s) > 1 else 0.0
    stalls = 0
    for i in range(len(s) - 1):
        if s[i] != 0:
            continue
        ref = [abs(s[j]) for j in (i - 2, i - 1, i + 2, i + 3) if 0 <= j < len(s)]
        r = statistics.median(ref) if ref else 0
        if r >= 2 and abs(s[i + 1]) >= 1.5 * r:
            stalls += 1
    return {'frames': len(s), 'reversals': reversals,
            'cov_smooth': resid / mean_sm if mean_sm else None,
            'max_jump': max((abs(q - p) for p, q in zip(s, s[1:])), default=0),
            'stalls': stalls, 'max_d': max(s), 'total': sum(s)}


def finger_sign(run, gesture):
    """+1 when content should move the way pmswipe's displacement counts positive (up / left)."""
    d, m = gesture['down'], gesture['move'] or gesture['up']
    if not m:
        return 1
    dx, dy = m['x2'] - d['x2'], m['y2'] - d['y2']
    if abs(dx) > abs(dy):
        return 1 if dx < 0 else -1
    return 1 if dy < 0 else -1 if dy > 0 else 1


def analyse_gesture(run, g, window_ms):
    t0 = g['down']['t']
    up = g['up']['t'] if g['up'] else t0
    end = min(g['next'], up + window_ms, run.t_end or up + window_ms)
    ticks = run.irq_ticks('irq186', t0, end)
    r = {'g': g['g'], 'start_ms': t0 - run.t_start, 'touch_ms': up - t0, 'frames': len(ticks)}
    if ticks:
        last = ticks[-1]
        span = last - t0
        d186 = len(ticks)
        d188 = run.irq_delta('irq188', t0, last)
        r['active_ms'] = span
        r['fps'] = (d186 - 1) * 1000 / (last - ticks[0]) if d186 > 1 and last > ticks[0] else None
        r['ratio'] = d186 / d188 if d188 else None
        iv = [b - a for a, b in zip(ticks, ticks[1:])]
        r['p50'], r['p95'], r['max'] = pct(iv, 50), pct(iv, 95), max(iv, default=None)
        r['gaps'] = sum(1 for x in iv if x > GAP_MS)
        for role in ('gui', 'render'):
            c = run.cpu_ms(role, t0, last)
            r[role + '_ms_frame'] = c / d186 if c is not None else None
        d212 = run.irq_delta('irq212', t0, last)
        r['pp_frame'] = d212 / d186 if d212 is not None else None
    if run.irq and 'freq0' in run.irq[0]:
        r['freq'] = [run.irq_at('freq0', t0 + k) for k in (0, 16, 33)]
    mv = g['move']
    if mv:
        first = [t for t in ticks if t > mv['t']]
        r['first_frame_ms'] = first[0] - mv['t'] if first else None
        moved = [f for f in run.frames if f['t'] > mv['t'] and f['t'] < end and f['d'] and not f['flags'] & UNUSABLE]
        r['latency_ms'] = moved[0]['t'] - mv['t'] if moved else None
    frames = [f for f in run.frames if t0 <= f['t'] < end]
    if frames:
        usable = [f for f in frames if not f['flags'] & UNUSABLE]
        r['track_frames'], r['track_unusable'] = len(frames), len(frames) - len(usable)
        r['skipped'] = sum(1 for f in frames if f['flags'] & FLAG_SKIP)
        sign = finger_sign(run, g)
        glide = [f['d'] for f in usable if f['t'] > up]
        r['glide'] = displacement_stats(glide, sign)
        if g['hold'] and mv:
            a, b = mv['t'] + 100, g['hold']['t']
            drag = [f for f in usable if a <= f['t'] < b]
            ds = [f['d'] * sign for f in drag]
            if len(ds) > 1:
                speed = float(run.meta.get('speed', 0) or 0)
                vel = [d / (q['t'] - p['t']) * 1000 for d, p, q in zip(ds[1:], drag, drag[1:]) if q['t'] > p['t']]
                r['drag'] = {'frames': len(ds), 'mean_d': statistics.fmean(ds), 'expected_d': speed / 60.8,
                             'cov_d': cov(ds), 'px_s': statistics.fmean(vel) if vel else None,
                             'cov_v': cov(vel), 'speed': speed}
    eint = run.irq_delta('irq145', t0, up) if run.meta.get('mode') == 'inject' else None
    if eint:
        r['eint'] = eint     # EINT ticks while pmswipe injected: possibly a real finger too
    return r


def analyse_idle(run, a=None, b=None):
    a = run.t_start if a is None else a
    b = run.t_end if b is None else b
    secs = (b - a) / 1000
    r = {'secs': secs}
    if secs <= 0:
        return r
    for name, key in (('irq186', 'frames_s'), ('irq188', 'refresh_s'), ('irq212', 'pp_s'), ('irq202', 'gp_s')):
        d = run.irq_delta(name, a, b)
        r[key] = d / secs if d is not None else None
    for role in ('gui', 'render', 'self'):
        c = run.cpu_ms(role, a, b)
        r[role + '_pct'] = c / (secs * 10) if c is not None else None
    v = run.thr_delta('gui_vcsw', a, b) if 'gui' in run.thr_names else None   # 0s when the app was not found
    r['wakeups_s'] = v / secs if v is not None else None
    r.update(gui_bursts(run, a, b))
    return r


def gui_bursts(run, a, b, step=10):
    """Bursts: runs of 50 ms windows holding >= 30 ms of GUI CPU, merged where they overlap."""
    if 'gui_run' not in (run.thr[0] if run.thr else {}):
        return {}
    grid = [a + i * step for i in range(int((b - a) // step) + 1)]
    cum = [run.thr_at('gui_run', t) / 1e6 for t in grid]
    per = [q - p for p, q in zip(cum, cum[1:])]
    n = BURST_WINDOW_MS // step
    hot = [i for i in range(len(per) - n + 1) if sum(per[i:i + n]) >= BURST_CPU_MS]
    bursts = []
    for i in hot:
        if bursts and i <= bursts[-1][1]:
            bursts[-1][1] = i + n
        else:
            bursts.append([i, i + n])
    lens = []          # first to last busy 10 ms slot (>= half on CPU), not the padded windows
    for s, e in bursts:
        busy = [i for i in range(s, e) if per[i] >= step / 2] or [s]
        lens.append((busy[-1] - busy[0] + 1) * step)
    cpu = [sum(per[s:e]) for s, e in bursts]
    starts = [grid[s] for s, _ in bursts]
    gaps = [q - p for p, q in zip(starts, starts[1:])]
    return {'bursts': len(bursts), 'burst_ms_p50': pct(lens, 50), 'burst_ms_max': max(lens, default=None),
            'burst_cpu_p50': pct(cpu, 50), 'burst_cpu_max': max(cpu, default=None),
            'burst_every_ms': pct(gaps, 50)}


def analyse_reports(run):
    reps = run.reps
    if not reps:
        return {}
    down = [r for r in reps if r['btn']]
    iv = [q['t'] - p['t'] for p, q in zip(down, down[1:]) if q['btn'] and p['btn'] and q['t'] - p['t'] < 100]
    gaps = [e['extra'] for e in run.events if e['what'] == 'down' and e['extra'] >= 0]
    return {'reports': len(reps), 'interval_p50': pct(iv, 50), 'interval_p95': pct(iv, 95), 'interval_max': max(iv, default=None),
            'major0': sum(1 for r in reps if r['flags'] & 1), 'no_contact': sum(1 for r in reps if r['flags'] & 2),
            'touches': sum(1 for e in run.events if e['what'] == 'down'),
            'relift_lt_100ms': sum(1 for x in gaps if x < 100), 'relift_ms': sorted(gaps)[:8]}


def fmt(v, nd=1):
    if v is None:
        return '-'
    if isinstance(v, float):
        return f'{v:.{nd}f}'
    return str(v)


def print_gesture(r):
    print(f"  gesture {r['g']} at +{r['start_ms'] / 1000:.2f} s (touch {r['touch_ms']:.0f} ms):"
          f" {r['frames']} frames in {fmt(r.get('active_ms'), 0)} ms")
    if r['frames']:
        print(f"    fps {fmt(r.get('fps'))}  d186/d188 {fmt(r.get('ratio'), 3)}  interval p50 {fmt(r.get('p50'))}"
              f" p95 {fmt(r.get('p95'))} max {fmt(r.get('max'))} ms  gaps>{GAP_MS:.0f}ms {r.get('gaps')}")
        print(f"    GUI {fmt(r.get('gui_ms_frame'), 2)} ms/frame  render {fmt(r.get('render_ms_frame'), 2)} ms/frame"
              f"  PP jobs/frame {fmt(r.get('pp_frame'), 2)}")
    if 'freq' in r:
        print('    cpu0 kHz at +0/+16/+33 ms: ' + '/'.join(fmt(f) for f in r['freq']))
    if 'first_frame_ms' in r:
        print(f"    first move -> first frame {fmt(r.get('first_frame_ms'))} ms, -> content moved {fmt(r.get('latency_ms'))} ms")
    if 'track_frames' in r:
        print(f"    tracked {r['track_frames']} frames ({r['track_unusable']} unusable, {r['skipped']} with a frame skipped)")
        gl = r.get('glide') or {}
        if gl:
            print(f"    glide: {gl['frames']} frames, {gl['total']} px, reversals {gl['reversals']}, CoV vs smoothed "
                  f"{fmt(gl['cov_smooth'], 3)}, largest jump {gl['max_jump']} px, zero-then-jump stalls {gl['stalls']}")
        dr = r.get('drag')
        if dr:
            print(f"    drag: {dr['frames']} frames, d {dr['mean_d']:.2f} px/frame (expected {dr['expected_d']:.2f} at"
                  f" {dr['speed']:.0f} px/s), CoV d {fmt(dr['cov_d'], 3)}, {fmt(dr['px_s'], 0)} px/s, CoV v {fmt(dr['cov_v'], 3)}")
    if r.get('eint'):
        print(f"    note: {r['eint']} EINT (IRQ 145) ticks during the injected touch: was a finger on the panel?")


def print_idle(r, title='idle'):
    print(f"  {title} {r['secs']:.1f} s: GUI {fmt(r.get('gui_pct'))} %  render {fmt(r.get('render_pct'))} %"
          f"  wakeups {fmt(r.get('wakeups_s'))}/s  Mali PP {fmt(r.get('pp_s'), 2)}/s  GP {fmt(r.get('gp_s'), 2)}/s"
          f"  frames {fmt(r.get('frames_s'))}/s  refresh {fmt(r.get('refresh_s'))}/s  sampler {fmt(r.get('self_pct'))} %")
    if 'bursts' in r:
        print(f"    GUI bursts (>= {BURST_CPU_MS} ms CPU in {BURST_WINDOW_MS} ms): {r['bursts']}, length p50"
              f" {fmt(r.get('burst_ms_p50'), 0)} max {fmt(r.get('burst_ms_max'), 0)} ms, CPU p50 {fmt(r.get('burst_cpu_p50'), 0)}"
              f" max {fmt(r.get('burst_cpu_max'), 0)} ms, every {fmt(r.get('burst_every_ms'), 0)} ms")


def summary(run, window_ms, idle=False):
    gs = [] if idle else [analyse_gesture(run, g, window_ms) for g in run.gestures()]
    return {'gestures': gs, 'idle': analyse_idle(run), 'reports': analyse_reports(run)}


def report(run, window_ms, idle=False):
    m = run.meta
    what = (f"{m.get('profile', '-')} speed {m.get('speed')} dir {m.get('dir')} repeat {m.get('repeat')}"
            if m.get('mode') == 'inject' else f"{m.get('secs')} s" + (' +listen' if m.get('mode') == 'sample' and m.get('listen') == '1' else ''))
    print(f"{run.label}: {m.get('mode')} {what} track {m.get('track')} ({run.path})")
    lost = {k: v for k, v in run.stats.items() if k.endswith('_lost') and v != '0'}
    if lost:
        print('  warning: rows lost (buffers full): ' + ', '.join(f'{k}={v}' for k, v in lost.items()))
    s = summary(run, window_ms, idle)
    for r in s['gestures']:
        print_gesture(r)
    if s['gestures']:
        med = medians(s['gestures'])
        print('  median over gestures: ' + ', '.join(f'{k} {fmt(v, 3 if k == "ratio" else 1)}' for k, v in med.items()))
    print_idle(s['idle'], 'whole run' if s['gestures'] else 'idle')
    rp = s['reports']
    if rp:
        print(f"  touch reports: {rp['reports']}, interval p50 {fmt(rp['interval_p50'])} p95 {fmt(rp['interval_p95'])}"
              f" max {fmt(rp['interval_max'])} ms, TOUCH_MAJOR 0 while down {rp['major0']}, down without contact"
              f" {rp['no_contact']}, touches {rp['touches']}, re-touch < 100 ms after a lift {rp['relift_lt_100ms']}"
              f" (shortest gaps {rp['relift_ms']})")
    return s


MEDIAN_KEYS = ('fps', 'ratio', 'p50', 'p95', 'max', 'gaps', 'gui_ms_frame', 'render_ms_frame', 'pp_frame',
               'first_frame_ms', 'latency_ms')


def medians(gs):
    out = {}
    for k in MEDIAN_KEYS:
        v = [g[k] for g in gs if g.get(k) is not None]
        if v:
            out[k] = statistics.median(v)
    for k in ('reversals', 'cov_smooth', 'max_jump', 'stalls'):
        v = [g['glide'][k] for g in gs if g.get('glide') and g['glide'].get(k) is not None]
        if v:
            out['glide_' + k] = statistics.median(v)
    v = [g['drag']['cov_d'] for g in gs if g.get('drag') and g['drag'].get('cov_d') is not None]
    if v:
        out['drag_cov_d'] = statistics.median(v)
    return out


def compare(a, b, window_ms, idle=False):
    sa, sb = summary(a, window_ms, idle), summary(b, window_ms, idle)
    rows = []
    if sa['gestures'] or sb['gestures']:
        ma, mb = medians(sa['gestures']), medians(sb['gestures'])
        rows.append(('gestures', len(sa['gestures']), len(sb['gestures'])))
        for k in list(MEDIAN_KEYS) + ['glide_reversals', 'glide_cov_smooth', 'glide_max_jump', 'glide_stalls', 'drag_cov_d']:
            if k in ma or k in mb:
                rows.append((k + ' (median)', ma.get(k), mb.get(k)))
    ia, ib = sa['idle'], sb['idle']
    for k in ('secs', 'gui_pct', 'render_pct', 'wakeups_s', 'pp_s', 'frames_s', 'bursts', 'burst_ms_p50',
              'burst_cpu_p50', 'burst_every_ms', 'self_pct'):
        if ia.get(k) is not None or ib.get(k) is not None:
            rows.append((('idle ' if not (sa['gestures'] or sb['gestures']) else 'run ') + k, ia.get(k), ib.get(k)))
    w = max(len(r[0]) for r in rows) if rows else 10
    la, lb = a.label[:14], b.label[:14]
    if la == lb:
        la, lb = pathlib.Path(a.path).stem[-14:], pathlib.Path(b.path).stem[-14:]
    print(f"{'':{w}}  {la:>14}  {lb:>14}  {'change':>10}")
    for name, va, vb in rows:
        ch = ''
        if isinstance(va, (int, float)) and isinstance(vb, (int, float)):
            diff = vb - va if abs(vb - va) > 1e-9 * max(abs(va), abs(vb), 1) else 0
            ch = f'{diff:+.3g}'
            if va:
                ch += f' ({diff / abs(va) * 100:+.0f}%)'
        print(f"{name:{w}}  {fmt(va, 3):>14}  {fmt(vb, 3):>14}  {ch:>10}")
    return rows


def resolve(arg, folder):
    p = pathlib.Path(arg)
    if p.is_file():
        return p
    q = pathlib.Path(folder) / f'pmswipe-{arg}.csv'
    if q.is_file():
        return q
    raise SystemExit(f'{arg}: no such CSV (nor {q})')


# ---- self-test on synthetic CSVs ----------------------------------------------------------------

def synth(path, kind):
    """A pmswipe-like CSV with known answers: 'flick' (60.8 fps glide, one stall, one reversal),
    'drag' (constant 400 px/s), or 'idle' (GUI bursts of 120 ms every 1.5 s)."""
    t0 = 1_000_000_000      # us
    lines = [f'# pmswipe r41 label=syn-{kind} mode={"sample" if kind == "idle" else "inject"} '
             f'profile={"-" if kind == "idle" else kind} x=240 y=650 dir=up speed={2000 if kind == "flick" else 400} '
             f'ms=120 hold=300 dist=300 hz=100 repeat=1 gap=2500 pre=500 post=3000 secs=30 irq_ms=2 thr_ms=10 '
             f'sample=1 listen=0 track=1 track_lines=x24+x240 pid=538 top_freq=1300000 listen_clock=- t0={t0} '
             f'threads=gui:538,render:1103,qthread927:927,pixmap:1048,self:2000',
             '#cols,irq,t_us,irq186,irq188,irq202,irq212,irq145,freq0',
             '#cols,thr,t_us,gui_run,gui_wait,render_run,render_wait,qthread927_run,qthread927_wait,pixmap_run,'
             'pixmap_wait,self_run,self_wait,gui_vcsw,online,top_time',
             '#cols,frame,t_us,irq186,yoff,d,da,db,q,q0,ca,cb,flags',
             '#cols,inj,t_us,g,x2,y2,down', '#cols,ev,t_us,g,what,x2,y2,extra',
             '#cols,rep,t_us,n,x2,y2,major,pressure,btn,flags']
    period = 1e6 / 60.8
    dur = 30_000_000 if kind == 'idle' else 4_000_000
    down = t0 + 500_000
    frames = [] if kind == 'idle' else [(t0 + 100_000, 0)]   # (t_us, d); pmswipe's reference frame first
    if kind == 'flick':
        up = down + 130_000
        lines += [f'ev,{t0},-1,run_start,0,0,0', f'ev,{down},0,down,480,1300,0', f'ev,{down + 10_000},0,move,480,1260,0',
                  f'ev,{up},0,up,480,1060,0', f'ev,{t0 + dur},-1,run_end,0,0,0']
        # frames from down+20 ms: 20 px/frame while touching, then a glide decaying 40 -> 0 over 90 frames
        t, i = down + 20_000, 0
        while t < up:
            frames.append((t, 20)); t += period
        for k in range(90):
            d = round(40 * (1 - k / 90))
            if k == 30:
                d = 0          # a stall ...
            if k == 31:
                d = 2 * round(40 * (1 - 31 / 90))   # ... then the catch-up jump
            if k == 50:
                d = -3         # one sign reversal
            if k == 60:
                frames.append((t + period * 1.6, d)); t += period * 2.6; continue   # one 2-refresh gap (~43 ms)
            frames.append((t, d)); t += period
    elif kind == 'drag':
        hold = down + 1_000_000
        up = hold + 300_000
        lines += [f'ev,{t0},-1,run_start,0,0,0', f'ev,{down},0,down,480,1300,0', f'ev,{down + 10_000},0,move,480,1292,0',
                  f'ev,{hold},0,hold,480,500,0', f'ev,{up},0,up,480,500,0', f'ev,{t0 + dur},-1,run_end,0,0,0']
        t = down + 30_000
        k = 0
        while t < hold:
            frames.append((t, 7 if k % 3 else 6)); t += period; k += 1    # 6.67 px/frame on average
    else:
        lines += [f'ev,{t0},-1,run_start,0,0,0', f'ev,{t0 + dur},-1,run_end,0,0,0']
    # IRQ rows: 188 every refresh, 186 at each frame, 212 two per frame plus 0.67/s idle, freq boost at touch
    refresh = [t0 + int(k * period) for k in range(int(dur / period) + 1)]
    pp_idle = [t0 + int(k * 1.5e6) for k in range(int(dur / 1.5e6) + 1)]
    evs = sorted([(t, 'r') for t in refresh] + [(int(t), 'f') for t, _ in frames] + [(t, 'p') for t in pp_idle] +
                 ([(down + 4000, 'boost'), (down + 2_000_000, 'unboost')] if kind != 'idle' else []))
    c = {'irq186': 5000, 'irq188': 80000, 'irq202': 100, 'irq212': 7000, 'irq145': 10}
    freq = 598000
    lines.append(f'irq,{t0},{c["irq186"]},{c["irq188"]},{c["irq202"]},{c["irq212"]},{c["irq145"]},{freq}')
    for t, what in evs:
        if what == 'r':
            c['irq188'] += 1
        elif what == 'f':
            c['irq186'] += 1; c['irq212'] += 2; c['irq202'] += 1
        elif what == 'p':
            c['irq212'] += 1
        elif what == 'boost':
            freq = 1300000
        else:
            freq = 598000
        lines.append(f'irq,{t},{c["irq186"]},{c["irq188"]},{c["irq202"]},{c["irq212"]},{c["irq145"]},{freq}')
    # thread rows every 10 ms; GUI: 1 ms per 10 ms, or 9 ms per 10 ms inside 120 ms bursts every 1.5 s (idle)
    gui = render = 0
    vcsw = 0
    ftimes = [t for t, _ in frames]
    fi = 0
    for k in range(dur // 10_000 + 1):
        t = t0 + k * 10_000
        in_burst = kind == 'idle' and (t - t0) % 1_500_000 < 120_000 and t - t0 >= 1_500_000
        gui += (9 if in_burst else 1) * 1_000_000
        while fi < len(ftimes) and ftimes[fi] < t:
            fi += 1; gui += 4_000_000; render += 3_000_000
        vcsw += 2
        lines.append(f'thr,{t},{gui},0,{render},0,0,0,0,0,{k * 200_000},0,{vcsw},3,{k // 100}')
    yoff = 0
    for i, (t, d) in enumerate(frames):
        yoff = (yoff + 800) % 2400
        flags = FLAG_NOREF if i == 0 else 0
        lines.append(f'frame,{int(t)},{5001 + i},{yoff},{d},{d},{d},300,9000,40,35,{flags}')
    lines.append('#stats irq_rows=1 irq_lost=0 thr_rows=1 thr_lost=0 frames=1 frames_lost=0 matched=1 reps=0 '
                 'reps_lost=0 inj=0 inj_lost=0 stopped=0')
    pathlib.Path(path).write_text('\n'.join(lines) + '\n')


def selftest():
    def near(v, want, tol, what):
        if v is None or abs(v - want) > tol:
            raise SystemExit(f'selftest: {what} = {v}, expected {want} +- {tol}')

    with tempfile.TemporaryDirectory() as d:
        f = os.path.join(d, 'pmswipe-syn-flick.csv')
        synth(f, 'flick')
        run = Run(f)
        (g,) = [analyse_gesture(run, x, 3000) for x in run.gestures()]
        near(g['fps'], 60.8, 1.5, 'flick fps')
        near(g['ratio'], 1.0, 0.07, 'flick d186/d188')
        near(g['p50'], REFRESH_MS, 1.0, 'flick interval p50')
        if g['gaps'] != 1:
            raise SystemExit(f"selftest: flick gaps = {g['gaps']}, expected 1")
        near(g['pp_frame'], 2.0, 0.1, 'flick PP jobs per frame')
        near(g['gui_ms_frame'], 4 + REFRESH_MS / 10, 0.3, 'flick GUI ms per frame')   # 4 per frame + 1 per 10 ms
        near(g['render_ms_frame'], 3.0, 0.3, 'flick render ms per frame')
        if g['freq'] != [598000, 1300000, 1300000]:
            raise SystemExit(f"selftest: freq = {g['freq']}")
        near(g['latency_ms'], 10.0, 0.5, 'flick latency')
        gl = g['glide']
        if gl['reversals'] != 2 or gl['stalls'] != 1:   # -3 inside a positive glide: two sign changes
            raise SystemExit(f'selftest: glide {gl}')
        near(gl['max_jump'], 52, 1, 'glide largest jump')
        f2 = os.path.join(d, 'pmswipe-syn-drag.csv')
        synth(f2, 'drag')
        run2 = Run(f2)
        (g2,) = [analyse_gesture(run2, x, 3000) for x in run2.gestures()]
        near(g2['drag']['mean_d'], 6.67, 0.1, 'drag px per frame')
        near(g2['drag']['expected_d'], 6.58, 0.01, 'drag expected px per frame')
        near(g2['drag']['cov_d'], 0.07, 0.01, 'drag CoV')
        near(g2['drag']['px_s'], 405, 10, 'drag px/s')
        f3 = os.path.join(d, 'pmswipe-syn-idle.csv')
        synth(f3, 'idle')
        run3 = Run(f3)
        idle = analyse_idle(run3)
        if idle['bursts'] != 19:
            raise SystemExit(f"selftest: idle bursts = {idle['bursts']}, expected 19")
        near(idle['burst_every_ms'], 1500, 15, 'burst interval')
        near(idle['burst_ms_p50'], 120, 10, 'burst length')
        near(idle['pp_s'], 0.67, 0.05, 'idle Mali PP/s')
        near(idle['wakeups_s'], 200, 2, 'idle wakeups/s')
        near(idle['gui_pct'], 17.0, 1.5, 'idle GUI %')
        near(idle['self_pct'], 2.0, 0.1, 'sampler %')
        import contextlib, io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            report(run, 3000)
            report(run2, 3000)
            report(run3, 3000)
            rows = compare(run, run2, 3000)
        if not any(r[0].startswith('fps') for r in rows) or 'glide: ' not in buf.getvalue():
            raise SystemExit('selftest: report/compare output incomplete')
        print('selftest: ok (flick, drag, idle, compare)')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('csv', nargs='*', help='pmswipe CSVs, or labels with --compare')
    ap.add_argument('--compare', nargs=2, metavar=('A', 'B'), help='two runs side by side')
    ap.add_argument('--idle', action='store_true', help='treat the whole run as an idle run')
    ap.add_argument('--window', type=int, default=3000, help='ms after the lift that belong to a gesture (3000)')
    ap.add_argument('--dir', default='.', help='folder for labels (pmswipe-LABEL.csv)')
    ap.add_argument('--selftest', action='store_true', help='check the analysis on synthetic CSVs')
    a = ap.parse_args()
    if a.selftest:
        selftest()
        return
    if a.compare:
        compare(Run(resolve(a.compare[0], a.dir)), Run(resolve(a.compare[1], a.dir)), a.window, a.idle)
        return
    if not a.csv:
        ap.error('give CSV files, --compare A B, or --selftest')
    for i, p in enumerate(a.csv):
        if i:
            print()
        report(Run(resolve(p, a.dir)), a.window, a.idle)


if __name__ == '__main__':
    main()
