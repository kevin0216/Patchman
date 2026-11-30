import QtQuick 2.3
import "Swipe.js" as Swipe
import "../common/ListEdges.js" as Edges

// Tap or sideways swipe area for rows beside Now Playing
MouseArea {
    id: area
    property real dx: 0                  // sideways travel while swiping
    readonly property bool swiping: axis === 1
    readonly property bool tapping: pressed && axis === 0 && !holding
    property int axis: 0                 // 0 unknown, 1 sideways, 2 upright
    property real x0: 0
    property real y0: 0
    property var track: []               // recent {x, t} for the release speed
    property real span: 480              // width a swipe is measured against
    signal swiped(int direction)         // +1 right, -1 left
    signal tapped()
    property bool holdable: false
    property int holdMs: 450
    property bool holding: false
    signal held(real at)
    signal heldMove(real at)
    signal dropped()
    // Once sideways or held, the list can't steal the press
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
