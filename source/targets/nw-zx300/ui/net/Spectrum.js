.pragma library
// NW-ZX300 port r41: the spectrum analyzer's frames, made as Sony's player makes them for its
// Spectrum Analyzer screen (HgrmMediaPlayerApp: the meter view model its MusicPlayerSpectrum screen
// runs, with its built-in AudioAnalyzerSettings, "Spectrum" ▸ "ViewModel"). The analyzer's levels
// (whole dB, 0 at full scale, -81 for nothing) are taken as dB below full scale (0 … 81), and every
// TICK_MS:
// - with new levels (all that came since the last frame: each band's lowest), a band rises to its
//   level at once, or falls FALL dB towards it; without, every band falls FALL dB;
// - a band's peak takes the band's level when the band is above it, and goes HOLD frames after
//   (1.2 s; it does not fall, it goes);
// - each becomes a segment index of Sony's SpectrumBar (SCALE: 0 all 31 segments lit, 31 none; 2 dB a
//   segment from -14 to -57 dB, more at either end), a bar one segment lower where its peak is
//   on its top segment (Sony draws that segment once).
// SpectrumView.qml hands them to Sony's SpectrumAnalyzer.frameUpdate(bars, peaks). It makes a frame
// as the levels come (about 30 a second, not Sony's 48): the fall and the hold go by the time since
// the last frame (FALL dB a TICK_MS, HOLD x TICK_MS), so they look as Sony's.

var BANDS = 12
var TICK_MS = 21          // view_update_timer_interval_ms
var FALL = 2              // fall_per_frame
var HOLD = 57             // peakhold_interval (frames)
var HOLD_MS = HOLD * TICK_MS
var LOUDEST = 0           // the levels kept, dB below full scale
var QUIETEST = 81
var SEGMENTS = 31
// scale: from, to (dB below full scale), dB a segment
var SCALE = [[0, 7, 4], [8, 13, 3], [14, 57, 2], [58, 63, 3], [64, 71, 4], [72, 76, 5]]

// a level (dB below full scale) as a segment index: 0 all lit … 31 none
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

// the view's state: every band empty, no peaks
function create() {
    return { level: filled(QUIETEST), peak: filled(QUIETEST), held: filled(0) }
}

// One frame, `ms` after the last (Sony's: TICK_MS). queued: the analyzer's levels that came since
// the last frame (arrays of BANDS dB values, 0 … -81). Returns { bars, peaks }: Sony's segment
// indexes.
function step(st, queued, ms) {
    if (ms === undefined) ms = TICK_MS
    var fall = FALL * ms / TICK_MS
    var i, now = []
    if (!queued || queued.length === 0) {
        for (i = 0; i < BANDS; i++) now.push(st.level[i] + fall)
    } else {
        // Sony merges what came since its last frame: each band's lowest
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
