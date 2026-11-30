.pragma library
// Self-calibrating battery percentage, shared by every status bar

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

/////////////////////////////////
// Shared, one copy per engine //
/////////////////////////////////
var owner = null          // BatteryState whose samples teach the learner
var subscribers = []      // every BatteryState, told each new shown value
var state = {}            // estimate every status bar shows
var learned = fresh()     // sag, drain rates and finishing times (battery-learn.json)
var runs = {}             // learner's recent samples
var lastClass = null      // owner's last class (10 s readings borrow it)
var io = freshIo()        // files, as BatteryState reads and writes them

function fresh() {
    return {sag: {}, rate: {}, chg: {}, loaded: false, dirty: false, urgent: false, savedAt: 0}
}
function freshIo() {
    // File state: saved, debug flag, reads started, last key written
    return {saved: null, debug: -1, loading: {}, written: ""}
}
function reset() {        // tests: back to start-up (live BatteryStates stay subscribed)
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

/////////////
// Classes //
/////////////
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
function guessClass(screen, usb) {   // 10 s reading: its screen and USB, the rest the owner's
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
function sagOf(L, c) {               // learned sag of the class (0 with USB, battery-only learning)
    if (!c || c.usb) return 0
    var x = features(c), s = 0
    for (var i = 0; i < FEATURES.length; i++) {
        var e = L.sag[FEATURES[i]]
        if (x[FEATURES[i]] && e && e.n >= C.sagMin) s += e.v
    }
    return s
}
function rateOf(L, c) {              // learned drain of the class in %/min, or -1
    var e = c ? L.rate[keyOf(c)] : null
    return e && e.n >= C.rateMin ? e.v : -1
}
function chargerOf(c) { return c && c.ac ? "ac" : "usb" }

//////////////
// Estimate //
//////////////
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
    // If unplugged with no reading taken, then the charge wasn't seen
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
function restore(st, s, now) {       // player restarted within 10 minutes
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
        // charge seen from battery: start from the last battery measurement (z)
        st.session = was === "dis" ? {key: chargerOf(c), last: now, cvAt: -1, cvFrom: 0, cvOk: false,
                                      from: Math.max(st.soc, Math.min(st.lastZ || 0, st.soc + C.bound))} : null
    } else {
        // A finishing phase to learn from: start and Full both seen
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
    if (s && s.cvAt < 0 && m >= C.cvRaw) {     // charger holds the voltage: finishing phase
        s.cvAt = now
        s.cvFrom = Math.max(st.soc, Math.min(99, m - (st.baseRaw - s.from)))   // also when asleep before
        s.cvOk = dt <= C.cvGap
    }
    if (s) s.last = now
    var e = s ? L.chg[s.key] : null, est
    if (e && e.n >= 1 && st.baseRaw < 100) {
        // learned: raw less the plug-in jump, then a line to 99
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
    var settled = st.window.length >= 2       // one reading after a gap could be a dip, wait for a second
    var minutes = (now - st.dropAt) / 60000
    var relax = now < (st.relaxUntil || 0)
    var rate = rateOf(L, c)
    var soc = st.soc
    if (!settled) {
    } else if (Math.min.apply(null, st.window) - soc >= C.recal && st.window.length === C.window
               && now - st.since > C.recalMs) {
        soc = Math.min(100, z)                             // clearly wrong, recalibrate up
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

//////////////////////////////////////
// Learner (owner's minute samples) //
//////////////////////////////////////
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
function close(L, R) {               // run ends: its last drain window, its pending class change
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

///////////////////////////
// Shared estimate (API) //
///////////////////////////
// One reading from any BatteryState (sampled: owner's, also teaches)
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
