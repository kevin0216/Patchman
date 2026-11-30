.pragma library
// NW-ZX300 port r41: the battery percentage that calibrates itself with normal use (BatteryState.qml).
//
// The kernel's capacity follows the battery voltage (no current, no coulomb counter): it sags under
// load, rebounds when the load drops and jumps when a charger raises the voltage. Every status bar's
// cluster has a BatteryState; they share one engine, and this library (one copy per engine) holds the
// one estimate they all show (state, published to every subscriber) and the one learner (learned),
// which only the BatteryState that claimed it feeds (claim/release), from one sample a minute.
//
// Load classes, from what the minute sample reads: the screen (backlight), DSEE (Ultimate, HX or
// none, /tmp/pm-dsee-active), the network player playing or loading (netplayd's st), Sony's function
// (the hook's func: 1 USB DAC, 7 Bluetooth receiver) and USB. A class's key is those five, e.g.
// "1u0-0": screen on, DSEE Ultimate, network player idle, no special function, no USB.
//
// Shown value: a state of charge (soc, a float shown rounded), stepped at every reading.
//  - On battery it never rises. raw is the median of the last 3 readings (a gap over 2 minutes
//    starts again, and the first reading after one is only followed with a second, so one dip at
//    wake-up does not count); the measurement z = raw + the learned sag of the class. Once the
//    class's drain rate is learned, soc falls at that rate (not across a gap: asleep) and is pulled
//    toward z by 5% a minute (1 - 0.95^minutes, so after a gap it mostly catches up), never more
//    than 1 point a minute; until then r3's filter on z: it holds, and falls toward z at most 1
//    point a minute. For 30 minutes after unplugging z is not followed (the voltage relaxes after
//    charging): soc falls at the learned rate, or at most 0.1 point a minute. Safety: at raw 10 or
//    less soc follows raw at once, and it is never above raw + 8. Up only after 10 minutes with
//    every reading 8+ above (r3), or when the charger was unplugged unseen (asleep): then up to z.
//  - On the charger it never falls, and it stays at 99 at most until the charger says Full (100).
//    Once the charger's finishing time is learned: while the current is constant, raw less its jump
//    at plug-in (from the last z on battery), then, from raw 99 (the charger holds the voltage), a
//    straight line to 99 over the learned finishing time; until then r3's: raw rescaled from the
//    pre-plug value to meet 100. Either rises at most 1 point per 30 s.
//
// Learner (battery-learn.json, a few hundred bytes):
//  - sag per load feature (screen, hx, ult, net, bt, dac): when the class changes in one feature
//    between two samples a minute apart, on battery without USB, the mean of the 3 samples before
//    minus the mean of the 3 after (2 at least each side), less the drain in between, is one
//    observation (not at raw 15 or less). A mean of the first 3, then a running average over 20 with
//    each observation clamped to 4 points from the estimate (an outlier guard); applied from 3.
//  - drain rate per class (%/min): the least-squares slope of raw over 15-30 minutes in one class on
//    battery (its first 3 minutes skipped, not in the 30 minutes after unplugging, not at raw 15 or
//    less); a running average over 10 with each window clamped near the estimate; used from 3.
//  - finishing time per charger (the ac or usb power supply online): minutes from raw 99 on the
//    charger to Full, both seen within 5 and 10 minutes; a running average over 5; used from 1.

var C = {
    window: 3, windowGap: 120000,
    low: 10, bound: 8, dropPerMin: 1, risePer: 30000,
    gain: 0.05,
    recal: 8, recalMs: 600000,
    relaxMs: 1800000, relaxRate: 0.1,
    restoreMs: 600000,
    sampleGap: 150000, edge: 3,
    sagMin: 3, sagWeight: 20, sagGuard: 4, sagLo: -3, sagHi: 20,
    rateSkip: 3, rateSpan: 15, rateMaxSpan: 30, rateMin: 3, rateWeight: 10, rateHi: 1.5,
    rateDefault: 0.1, rateFloor: 15,
    cvRaw: 99, cvGap: 300000, fullGap: 600000, cvMin: 5, cvMax: 300, cvWeight: 5,
    saveMs: 600000
}
var FEATURES = ["scr", "hx", "ult", "net", "bt", "dac"]

// ---- shared, one copy per engine ---------------------------------------------------------------
var owner = null          // the BatteryState whose samples teach the learner
var subscribers = []      // every BatteryState: told each new shown value
var state = {}            // the estimate every status bar shows
var learned = fresh()     // sag, drain rates and finishing times (battery-learn.json)
var runs = {}             // the learner's recent samples
var lastClass = null      // the owner's last class (the 10 s readings borrow it)
var io = freshIo()        // the files, as BatteryState reads and writes them

function fresh() {
    return {sag: {}, rate: {}, chg: {}, loaded: false, dirty: false, urgent: false, savedAt: 0}
}
function freshIo() {
    // saved: battery-shown.json as read at start-up; debug: -1 not known yet, 0, 1
    // (/contents/Nextman-debug or Patchman-debug at start-up); loading: the reads started;
    // written: battery-shown.json's last contents key
    return {saved: null, debug: -1, loading: {}, written: ""}
}
function reset() {        // tests: as at start-up (the BatteryStates alive stay subscribed)
    owner = null; state = {}; learned = fresh(); runs = {}; lastClass = null; io = freshIo()
}
function claim(item) {
    if (owner === null) owner = item
    return owner === item
}
function release(item) {
    if (owner === item) owner = null
}
function subscribe(item) {
    if (subscribers.indexOf(item) < 0) subscribers.push(item)
}
function unsubscribe(item) {
    var i = subscribers.indexOf(item)
    if (i >= 0) subscribers.splice(i, 1)
}
function publish(shown, status, raw) {
    for (var i = 0; i < subscribers.length; i++) subscribers[i].adopt(shown, status, raw)
}

// ---- classes ------------------------------------------------------------------------------------
function classOf(v) {
    var d = String(v.dsee || "").charAt(0)
    var st = /"st"\s*:\s*"(\w*)"/.exec(String(v.net || ""))
    var func = /\bfunc (-?\d+)/.exec(String(v.app || ""))
    var f = func ? Number(func[1]) : 0
    return {scr: /^\d+$/.test(v.br) && Number(v.br) > 0 ? 1 : 0,
            dsee: d === "u" ? "u" : (d === "h" ? "h" : "-"),
            net: st && (st[1] === "playing" || st[1] === "loading") ? 1 : 0,
            func: f === 1 ? "d" : (f === 7 ? "b" : "-"),
            usb: v.usb === "1" ? 1 : 0, ac: v.ac === "1" ? 1 : 0}
}
function guessClass(screen, usb) {   // a 10 s reading: the screen and USB it read, the rest the owner's
    var c = lastClass || {scr: 1, dsee: "-", net: 0, func: "-", usb: 0, ac: 0}
    return {scr: screen ? 1 : 0, dsee: c.dsee, net: c.net, func: c.func, usb: usb ? 1 : 0, ac: c.ac}
}
function keyOf(c) {
    return (c.scr ? "1" : "0") + c.dsee + (c.net ? "1" : "0") + c.func + (c.usb ? "1" : "0")
}
function features(c) {
    return {scr: c.scr ? 1 : 0, hx: c.dsee === "h" ? 1 : 0, ult: c.dsee === "u" ? 1 : 0,
            net: c.net ? 1 : 0, bt: c.func === "b" ? 1 : 0, dac: c.func === "d" ? 1 : 0}
}
function sagOf(L, c) {               // learned sag of the class (0 with USB: no battery-only learning)
    if (!c || c.usb) return 0
    var x = features(c), s = 0
    for (var i = 0; i < FEATURES.length; i++) {
        var e = L.sag[FEATURES[i]]
        if (x[FEATURES[i]] && e && e.n >= C.sagMin) s += e.v
    }
    return s
}
function rateOf(L, c) {              // learned drain of the class, %/min, or -1
    var e = c ? L.rate[keyOf(c)] : null
    return e && e.n >= C.rateMin ? e.v : -1
}
function chargerOf(c) { return c && c.ac ? "ac" : "usb" }

// ---- the estimate -------------------------------------------------------------------------------
function modeOf(status) { return status === "Full" ? "full" : (status === "Charging" ? "chg" : "dis") }
function median(values) {
    var v = values.slice(0).sort(function (a, b) { return a - b })
    return v[Math.floor(v.length / 2)]
}
function shownOf(st) { return st.soc >= 0 ? Math.round(st.soc) : -1 }

function step(st, L, raw, status, now, c, savedState) {
    var mode = modeOf(status)
    st.status = status
    if (!(st.soc >= 0)) restore(st, savedState, now)
    var dt = st.lastAt === undefined ? 0 : Math.max(0, now - st.lastAt)
    // unplugged while no reading was taken (asleep on the charger): the charge since was not seen
    var unseen = st.soc >= 0 && mode === "dis" && st.mode !== "dis" && dt > C.windowGap
    if (st.soc >= 0 && mode !== st.mode) enter(st, mode, raw, now, c)
    if (!st.window || dt > C.windowGap) {
        st.window = []
        if (st.lastAt !== undefined && dt > C.windowGap) st.gap = true   // no drain predicted across it
    }
    st.lastAt = now
    st.window.push(raw)
    while (st.window.length > C.window) st.window.shift()
    var m = median(st.window)
    if (unseen) st.soc = Math.max(st.soc, Math.min(100, m + sagOf(L, c), m + C.bound))
    if (!(st.soc >= 0)) first(st, L, mode, m, now, c)
    else if (mode === "full") st.soc = 100
    else if (mode === "chg") charge(st, L, m, now, dt, c)
    else discharge(st, L, m, now, c)
    return shownOf(st)
}
function restore(st, s, now) {       // the player restarted within 10 minutes
    if (!s || !(now - s.t >= 0 && now - s.t < C.restoreMs)) return
    var soc = typeof s.soc === "number" ? s.soc : s.shown
    if (!(soc >= 0 && soc <= 100)) return
    st.soc = soc
    st.mode = s.mode
    st.base = s.base
    st.baseRaw = s.baseRaw
    st.relaxUntil = s.relaxUntil > now ? s.relaxUntil : 0
    st.window = []
    st.since = st.dropAt = st.riseAt = now
}
function first(st, L, mode, m, now, c) {
    st.mode = mode
    st.soc = mode === "full" ? 100 : (mode === "chg" ? Math.min(99, m) : Math.min(100, m + sagOf(L, c), m + C.bound))
    st.base = st.soc
    st.baseRaw = m
    st.relaxUntil = 0
    st.since = st.dropAt = st.riseAt = now
}
function enter(st, mode, raw, now, c) {
    var was = st.mode
    if (mode === "chg") {
        st.base = st.soc
        st.baseRaw = raw
        // a charge seen from battery: the charge before it is the last measurement on battery (z),
        // which near empty is above the shown value (that follows raw there)
        st.session = was === "dis" ? {key: chargerOf(c), last: now, cvAt: -1, cvFrom: 0, cvOk: false,
                                      from: Math.max(st.soc, Math.min(st.lastZ || 0, st.soc + C.bound))} : null
    } else {
        // a finishing phase to learn from: its start and Full both seen within minutes
        var s = st.session
        if (mode === "full" && was === "chg" && s && s.cvOk && now - s.last <= C.fullGap
                && now - s.cvAt >= C.cvMin * 60000)
            st.finished = {key: s.key, minutes: (now - s.cvAt) / 60000}
        st.session = null
        if (mode === "dis" && was !== "dis") st.relaxUntil = now + C.relaxMs
    }
    st.mode = mode
    st.window = []
    st.since = st.dropAt = st.riseAt = now
}
function charge(st, L, m, now, dt, c) {
    var s = st.session
    if (s && s.cvAt < 0 && m >= C.cvRaw) {     // the charger holds the voltage: the finishing phase
        s.cvAt = now
        s.cvFrom = Math.max(st.soc, Math.min(99, m - (st.baseRaw - s.from)))   // (also when asleep before)
        s.cvOk = dt <= C.cvGap
    }
    if (s) s.last = now
    var e = s ? L.chg[s.key] : null, est
    if (e && e.n >= 1 && st.baseRaw < 100) {
        // learned: raw less the plug-in jump while the current is constant, then from 99 raw a
        // straight line to 99 over the learned finishing time
        est = s.cvAt < 0 ? Math.round(m - (st.baseRaw - s.from))
              : s.cvFrom + (99 - s.cvFrom) * Math.min(1, (now - s.cvAt) / (e.v * 60000))
    } else {
        est = st.baseRaw >= 100 ? 99 : Math.round(st.base + (m - st.baseRaw) * (100 - st.base) / (100 - st.baseRaw))
    }
    est = Math.max(st.base, Math.min(99, est))
    if (est <= st.soc) {
        st.riseAt = now
        return
    }
    var up = Math.floor((now - st.riseAt) / C.risePer)
    if (up >= 1) {
        st.soc = Math.min(est, st.soc + up)
        st.riseAt = now
    }
}
function discharge(st, L, m, now, c) {
    var sag = sagOf(L, c), z = m + sag
    st.lastZ = z
    var settled = st.window.length >= 2       // one reading after a gap could be a dip: wait for a second
    var minutes = (now - st.dropAt) / 60000
    var relax = now < (st.relaxUntil || 0)
    var rate = rateOf(L, c)
    var soc = st.soc
    if (!settled) {
    } else if (Math.min.apply(null, st.window) - soc >= C.recal && st.window.length === C.window
               && now - st.since > C.recalMs) {
        soc = Math.min(100, z)                             // r3: clearly wrong, recalibrate up
        st.dropAt = now
    } else if (rate >= 0) {
        var pred = soc - (st.gap ? 0 : rate * minutes)
        var k = relax ? 0 : 1 - Math.pow(1 - C.gain, minutes)
        soc = Math.max(Math.min(soc, pred + k * (z - pred)), soc - C.dropPerMin * minutes)
        st.dropAt = now
    } else if (z >= soc) {
        st.dropAt = now
    } else if (relax) {
        soc = Math.max(z, soc - C.relaxRate * minutes)
        st.dropAt = now
    } else if (minutes >= 1) {
        soc = Math.max(z, soc - Math.floor(minutes))
        st.dropAt = now
    }
    if (settled) {
        st.gap = false
        soc = Math.min(soc, 100, m + C.bound)
    }
    if (m <= C.low && m < soc) {
        soc = m
        st.dropAt = now
    }
    st.soc = Math.max(0, soc)
}

// ---- the learner (owner's samples, one a minute) ------------------------------------------------
function learn(L, R, st, t, raw, status, c) {
    if (st.finished) {
        learnCharge(L, st.finished)
        st.finished = null
    }
    var prev = R.last
    R.last = {t: t, raw: raw}
    var joined = !!prev && t > prev.t && t - prev.t <= C.sampleGap
    var run = R.run
    if (modeOf(status) !== "dis" || !c) {
        close(L, R)
        R.run = null
        return
    }
    var key = keyOf(c)
    if (!run || !joined || run.key !== key) {
        close(L, R)
        var f = joined && run ? changed(run.c, c) : null
        if (f && run.edge.length >= 2) R.pending = {f: f.name, sign: f.sign, pre: run.edge, post: [], keys: [run.key, key]}
        run = R.run = {key: key, c: c, n: 0, edge: [], win: []}
    }
    var p = {t: t, raw: raw}
    run.n++
    run.edge.push(p)
    if (run.edge.length > C.edge) run.edge.shift()
    if (R.pending) {
        R.pending.post.push(p)
        if (R.pending.post.length >= C.edge) settle(L, R)
    }
    if (run.n > C.rateSkip && t >= (st.relaxUntil || 0) && raw > C.rateFloor) {
        run.win.push(p)
        if ((t - run.win[0].t) / 60000 >= C.rateMaxSpan) {
            fit(L, key, run.win)
            run.win = [p]
        }
    } else {
        run.win = []
    }
}
function close(L, R) {               // a run ends: its last drain window, its pending class change
    if (R.run) fit(L, R.run.key, R.run.win)
    settle(L, R)
}
function changed(a, b) {             // the one feature that changed, battery only
    if (a.usb || b.usb) return null
    var x = features(a), y = features(b), found = null
    for (var i = 0; i < FEATURES.length; i++) {
        var f = FEATURES[i]
        if (x[f] === y[f]) continue
        if (found) return null
        found = {name: f, sign: y[f] - x[f]}
    }
    return found
}
function mean(points) {
    var t = 0, r = 0
    for (var i = 0; i < points.length; i++) { t += points[i].t; r += points[i].raw }
    return {t: t / points.length, raw: r / points.length}
}
function settle(L, R) {
    var p = R.pending
    R.pending = null
    if (!p || p.post.length < 2) return
    var a = mean(p.pre), b = mean(p.post)
    if (Math.min(a.raw, b.raw) <= C.rateFloor) return     // near empty the curve is steep
    var rates = [], r = 0
    for (var i = 0; i < p.keys.length; i++) {
        var e = L.rate[p.keys[i]]
        if (e && e.n >= C.rateMin) rates.push(e.v)
    }
    for (i = 0; i < rates.length; i++) r += rates[i] / rates.length
    if (!rates.length) r = C.rateDefault
    updateSag(L, p.f, p.sign * ((a.raw - b.raw) - r * (b.t - a.t) / 60000))
}
function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
function updateSag(L, f, obs) {
    var e = L.sag[f] || (L.sag[f] = {v: 0, n: 0})
    if (e.n >= C.sagMin) obs = clamp(obs, e.v - C.sagGuard, e.v + C.sagGuard)
    obs = clamp(obs, C.sagLo, C.sagHi)
    e.v += (obs - e.v) / Math.min(e.n + 1, C.sagWeight)
    e.n++
    L.dirty = true
    if (e.n === C.sagMin) L.urgent = true
}
function fit(L, key, win) {
    var n = win.length
    if (n < 3 || (win[n - 1].t - win[0].t) / 60000 < C.rateSpan) return
    var a = mean(win), sxy = 0, sxx = 0
    for (var i = 0; i < n; i++) {
        var x = (win[i].t - a.t) / 60000
        sxy += x * (win[i].raw - a.raw)
        sxx += x * x
    }
    var obs = clamp(-sxy / sxx, 0, C.rateHi)
    var e = L.rate[key] || (L.rate[key] = {v: 0, n: 0})
    if (e.n >= C.rateMin) {
        var g = Math.max(0.08, 0.6 * e.v)
        obs = clamp(obs, e.v - g, e.v + g)
    }
    e.v += (obs - e.v) / Math.min(e.n + 1, C.rateWeight)
    e.n++
    L.dirty = true
    if (e.n === C.rateMin) L.urgent = true
}
function learnCharge(L, f) {
    var e = L.chg[f.key] || (L.chg[f.key] = {v: 0, n: 0})
    e.v += (clamp(f.minutes, C.cvMin, C.cvMax) - e.v) / Math.min(e.n + 1, C.cvWeight)
    e.n++
    L.dirty = true
    L.urgent = true
}

// ---- the shared estimate, as BatteryState uses it -----------------------------------------------
// One reading from any BatteryState (sampled: the owner's minute sample, which also teaches).
function observe(item, raw, status, now, c, sampled) {
    var shown = step(state, learned, raw, status, now, c, io.saved)
    if (sampled && claim(item)) {
        lastClass = c
        if (learned.loaded) learn(learned, runs, state, now, raw, status, c)
    }
    return shown
}
function shown() { return shownOf(state) }
function recent(now) { return state.soc >= 0 && now - state.lastAt <= C.windowGap }
function saveDue(now) {
    return learned.loaded && learned.dirty && (learned.urgent || now - learned.savedAt >= C.saveMs)
}
function round3(v) { return Math.round(v * 1000) / 1000 }
function pack(L, now) {
    var out = {version: 1, t: now, sag: {}, rate: {}, chg: {}}
    var parts = ["sag", "rate", "chg"]
    for (var p = 0; p < parts.length; p++) {
        var from = L[parts[p]]
        for (var k in from) out[parts[p]][k] = [round3(from[k].v), from[k].n]
    }
    return JSON.stringify(out)
}
function unpack(L, text) {
    var j
    try { j = JSON.parse(text) } catch (error) { return false }
    if (!j || j.version !== 1) return false
    var parts = ["sag", "rate", "chg"]
    for (var p = 0; p < parts.length; p++) {
        var from = j[parts[p]] || {}
        for (var k in from) {
            var e = from[k]
            if (e && typeof e[0] === "number" && isFinite(e[0]) && e[1] >= 0)
                L[parts[p]][k] = {v: e[0], n: Math.floor(e[1])}
        }
    }
    return true
}
function packShown(now) {
    var st = state
    return JSON.stringify({version: 2, t: now, shown: shownOf(st), soc: Math.round(st.soc * 100) / 100,
                           mode: st.mode, base: st.base, baseRaw: st.baseRaw, relaxUntil: st.relaxUntil || 0})
}
