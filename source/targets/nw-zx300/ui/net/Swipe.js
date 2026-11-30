.pragma library
// Sideways swipe detection for Now Playing and its side panels

var LOCK = 10          // px before the direction is known
var WINDOW = 100       // release speed window in ms
var FLICK_DISTANCE = 24
var FLICK_SPEED = 0.3  // px per ms
var FAR = 1 / 6        // of the width

// drag axis: 0 unknown, 1 sideways, 2 upright
function lock(dx, dy) {
    var ax = Math.abs(dx), ay = Math.abs(dy)
    if (ax > LOCK && ax > ay) return 1
    if (ay > LOCK && ay >= ax) return 2
    return 0
}

// add a position, drop the ones older than the window
function add(track, x) {
    var now = Date.now(), t = []
    for (var i = 0; i < track.length; i++) if (now - track[i].t <= WINDOW) t.push(track[i])
    t.push({ x: x, t: now })
    return t
}

// speed in px per ms (0 when no time passed)
function speed(track) {
    if (track.length < 2) return 0
    var a = track[0], b = track[track.length - 1]
    return b.t > a.t ? (b.x - a.x) / (b.t - a.t) : 0
}

// swipe result: +1 right, -1 left, 0 none
function decide(dx, v, width) {
    var far = width * FAR
    if (dx > far || (dx > FLICK_DISTANCE && v > FLICK_SPEED)) return 1
    if (dx < -far || (dx < -FLICK_DISTANCE && v < -FLICK_SPEED)) return -1
    return 0
}
