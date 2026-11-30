.pragma library
// Spectrum analyzer frames, same math as Sony's

var BANDS = 12
var TICK_MS = 21          // view_update_timer_interval_ms
var FALL = 2              // fall_per_frame
var HOLD = 57             // peakhold_interval (frames)
var HOLD_MS = HOLD * TICK_MS
var LOUDEST = 0           // dB below full scale
var QUIETEST = 81
var SEGMENTS = 31
// scale: from, to (dB below full scale), dB per segment
var SCALE = [[0, 7, 4], [8, 13, 3], [14, 57, 2], [58, 63, 3], [64, 71, 4], [72, 76, 5]]

// level to segment index (0 all lit ... 31 none)
function segment(x) {
    if (x < SCALE[0][0]) return 0
    if (x > SCALE[SCALE.length - 1][1]) return SEGMENTS
    var before = 0
    for (var i = 0; i < SCALE.length; i++) {
        var s = SCALE[i]
        if (x >= s[0] && x <= s[1]) return before + Math.floor((x - s[0]) / s[2])
        before += Math.floor((s[1] + 1 - s[0]) / s[2])
    }
    return SEGMENTS
}

function filled(v) {
    var a = []
    for (var i = 0; i < BANDS; i++) a.push(v)
    return a
}

// empty state, no peaks
function create() {
    return { level: filled(QUIETEST), peak: filled(QUIETEST), held: filled(0) }
}

// one frame ms after the last, returns {bars, peaks}
function step(st, queued, ms) {
    if (ms === undefined) ms = TICK_MS
    var fall = FALL * ms / TICK_MS
    var i, now = []
    if (!queued || queued.length === 0) {
        for (i = 0; i < BANDS; i++) now.push(st.level[i] + fall)
    } else {
        // Merge the queued levels (each band's lowest, like Sony)
        var merged = filled(-1000)
        for (var q = 0; q < queued.length; q++)
            for (i = 0; i < BANDS; i++) {
                var x = -queued[q][i]
                if (isNaN(x)) x = QUIETEST
                if (x > merged[i]) merged[i] = x
            }
        for (i = 0; i < BANDS; i++) {
            var was = st.level[i]
            now.push(was < merged[i] ? was + fall : merged[i])
        }
    }
    var bars = [], peaks = []
    for (i = 0; i < BANDS; i++) {
        var l = Math.max(LOUDEST, Math.min(QUIETEST, now[i]))
        st.level[i] = l
        if (l < st.peak[i]) { st.peak[i] = l; st.held[i] = 0 }
        if (st.held[i] >= HOLD_MS) { st.peak[i] = QUIETEST; st.held[i] = 0 }
        var bar = segment(l), peak = segment(st.peak[i])
        if (bar === peak) bar++
        bars.push(bar)
        peaks.push(peak)
    }
    for (i = 0; i < BANDS; i++) st.held[i] += ms
    return { bars: bars, peaks: peaks }
}

// nothing shown and nothing to fall
function atRest(st) {
    for (var i = 0; i < BANDS; i++) if (st.level[i] < QUIETEST || st.peak[i] < QUIETEST) return false
    return true
}
