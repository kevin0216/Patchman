.pragma library
// NW-ZX300 port r39: the sideways swipes of Now Playing and the panels beside it (Up next,
// Favorites): which way a drag goes, how fast it was let go, and whether it was a swipe.
// On the player (2026-11-29) a swipe often sprang back: the drag counted as sideways only after
// 16 px, so a list under it took the press first; the speed came from the last move alone, the
// slowest; and it had to reach a quarter of the screen. Now: sideways after 10 px (and the list is
// kept off from then on, SwipeArea's preventStealing); the speed over the last 100 ms; a sixth of
// the screen, or a flick of 24 px at 0.3 px/ms.

var LOCK = 10          // px before a drag's direction is known
var WINDOW = 100       // ms of movement the release speed is measured over
var FLICK_DISTANCE = 24
var FLICK_SPEED = 0.3  // px per ms
var FAR = 1 / 6        // of the width

// 0 not yet known, 1 sideways, 2 upright
function lock(dx, dy) {
    var ax = Math.abs(dx), ay = Math.abs(dy)
    if (ax > LOCK && ax > ay) return 1
    if (ay > LOCK && ay >= ax) return 2
    return 0
}

// the track with a new position (now), older than the window dropped
function add(track, x) {
    var now = Date.now(), t = []
    for (var i = 0; i < track.length; i++) if (now - track[i].t <= WINDOW) t.push(track[i])
    t.push({ x: x, t: now })
    return t
}

// px per ms over the track (0 when it spans no time)
function speed(track) {
    if (track.length < 2) return 0
    var a = track[0], b = track[track.length - 1]
    return b.t > a.t ? (b.x - a.x) / (b.t - a.t) : 0
}

// +1 a swipe to the right, -1 to the left, 0 none
function decide(dx, v, width) {
    var far = width * FAR
    if (dx > far || (dx > FLICK_DISTANCE && v > FLICK_SPEED)) return 1
    if (dx < -far || (dx < -FLICK_DISTANCE && v < -FLICK_SPEED)) return -1
    return 0
}
