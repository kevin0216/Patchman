import QtQuick 2.3
import "Swipe.js" as Swipe
import "../common/ListEdges.js" as Edges

// NW-ZX300 port r39: a press area that tells a tap from a sideways swipe, for the rows of the
// panels beside Now Playing (Up next on the left, Favorites on the right), as Sony's player
// screens move to the list beside them. A drag that starts sideways (Swipe.lock) is followed (dx)
// and, from then on, kept from the list it is in; let go past Swipe.far or flicked (Swipe.flick),
// it is a swipe. One that starts upright is left to the list (it takes the press over and
// scrolls); a press that hardly moves is a tap.
// r39: with `holdable`, a press held still for holdMs picks the row up (Up next's drag and drop):
// from then on it is neither a tap nor a swipe, the list cannot take it, and the finger's moves
// are told (heldMove, in this area's coordinates) until it is let go (dropped).
// The swipe is measured on the screen (x0, y0, dx, track): the list it moves (Up next, Favorites)
// moves this area with it, and measured on the area each move moved the finger back (it shook).
// r45: an upright press tells the list's edge glow what the finger does (ui/common), as Sony's rows do.
MouseArea {
    id: area
    property real dx: 0                  // the finger's sideways travel while it swipes
    readonly property bool swiping: axis === 1
    readonly property bool tapping: pressed && axis === 0 && !holding
    property int axis: 0                 // 0 not yet known, 1 sideways, 2 upright
    property real x0: 0
    property real y0: 0
    property var track: []               // recent { x, t } for the speed at release
    property real span: 480              // the width a swipe is measured against
    signal swiped(int direction)         // +1 to the right, -1 to the left
    signal tapped()
    property bool holdable: false
    property int holdMs: 450
    property bool holding: false
    signal held(real at)
    signal heldMove(real at)
    signal dropped()
    // once sideways (or held), the list under it cannot take the press away (it would end the swipe)
    preventStealing: axis === 1 || holding
    function settle() { axis = 0; dx = 0; track = [] }
    Timer {
        id: holdTimer
        interval: area.holdMs
        onTriggered: if (area.pressed && area.axis === 0) { area.holding = true; area.held(area.lastY) }
    }
    property real lastY: 0
    function onScreen(mouse) { return mapToItem(null, mouse.x, mouse.y) }
    onPressed: {
        var p = onScreen(mouse)
        x0 = p.x; y0 = p.y; lastY = mouse.y; settle(); track = Swipe.add([], p.x)
        if (holdable) holdTimer.restart()
        Edges.press(area, mouse.y)
    }
    onPositionChanged: {
        lastY = mouse.y
        if (holding) { heldMove(mouse.y); return }
        var p = onScreen(mouse)
        var ddx = p.x - x0, ddy = p.y - y0
        if (axis === 0) axis = Swipe.lock(ddx, ddy)
        if (axis !== 0) holdTimer.stop()
        if (axis !== 1) { Edges.move(area, mouse.y); return }
        track = Swipe.add(track, p.x)
        dx = ddx
    }
    onReleased: {
        holdTimer.stop()
        Edges.release(area)
        if (holding) { holding = false; settle(); dropped(); return }
        var p = onScreen(mouse)
        var was = axis, d = p.x - x0, v = Swipe.speed(Swipe.add(track, p.x))
        settle()
        if (was === 1) {
            var dir = Swipe.decide(d, v, span)
            if (dir !== 0) swiped(dir)
        } else if (was === 0) {
            tapped()
        }
    }
    onCanceled: { holdTimer.stop(); Edges.release(area); settle(); if (holding) { holding = false; dropped() } }
}
