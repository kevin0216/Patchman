import QtQuick 2.3

// NW-ZX300 port r39: while a song loads, a spinner in the play button's black centre instead of its
// glyph (the theme draws ring and glyph as one image); the button still pauses. Now Playing and the
// mini player.
Item {
    id: mark
    property var net: null
    width: 58
    height: 58
    // (r42: and while playback waits for the network, netplayd's buffering)
    visible: !!net && (net.st === "loading" || !!net.buffering)
    Rectangle { anchors.fill: parent; radius: width / 2; color: "black" }
    Canvas {
        anchors.centerIn: parent
        width: 40
        height: 40
        onPaint: {
            var c = getContext("2d")
            c.clearRect(0, 0, width, height)
            c.strokeStyle = "white"
            c.lineWidth = 4
            c.lineCap = "round"
            c.beginPath()
            c.arc(20, 20, 16, 0, Math.PI * 1.5, false)
            c.stroke()
        }
        RotationAnimation on rotation {
            running: mark.visible
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
        }
    }
}
