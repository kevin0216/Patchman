import QtQuick 2.3

// NW-ZX300 port r46: the downloads' mark, in the stroke of Home's own row icons (MusicPanel's
// search, account, Recently played and Favorites): an arrow down into a tray. `size` 34 for a row's
// icon; a row's downloaded mark is smaller (NetRow), `filled` when the song is here (an outline while
// it waits).
Canvas {
    id: mark
    property real size: 34
    property color color: "white"
    property bool filled: true
    width: size
    height: size
    onColorChanged: requestPaint()
    onFilledChanged: requestPaint()
    onPaint: {
        var c = getContext("2d")
        var k = size / 34
        c.clearRect(0, 0, width, height)
        c.strokeStyle = color
        c.fillStyle = color
        c.lineWidth = Math.max(1.5, 3 * k)
        c.lineCap = "round"
        c.lineJoin = "round"
        if (!filled) c.globalAlpha = 0.55
        c.beginPath(); c.moveTo(17 * k, 3 * k); c.lineTo(17 * k, 21 * k); c.stroke()
        c.beginPath(); c.moveTo(9 * k, 13 * k); c.lineTo(17 * k, 21 * k); c.lineTo(25 * k, 13 * k); c.stroke()
        c.beginPath(); c.moveTo(4 * k, 22 * k); c.lineTo(4 * k, 30 * k); c.lineTo(30 * k, 30 * k); c.lineTo(30 * k, 22 * k); c.stroke()
    }
}
