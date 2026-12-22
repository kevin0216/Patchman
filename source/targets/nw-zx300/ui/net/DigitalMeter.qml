import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"

// Digital level meter for Now Playing
Item {
    id: meter
    objectName: "patchmanNetMeter"
    property var net: null
    property real levelLeft: -100      // dBFS as drawn
    property real levelRight: -100
    width: 480
    height: 72

    readonly property var marks: [-60, -40, -30, -20, -10, -5, 0]   // -60 means -∞
    readonly property var labels: ["-∞", "-40", "-30", "-20", "-10", "-5", "0"]
    readonly property real x0: 40
    readonly property real span: 400
    // Level to x position (piecewise, labels are evenly spaced)
    function position(db) {
        var m = marks, step = span / (m.length - 1)
        if (db <= m[0]) return x0
        for (var i = 1; i < m.length; i++)
            if (db <= m[i]) return x0 + step * (i - 1 + (db - m[i - 1]) / (m[i] - m[i - 1]))
        return x0 + span
    }
    function fall(shown, now, ms) { return Math.max(now, shown - 20 * ms / 1000) }

    Repeater {
        model: meter.labels.length
        SCmnLabel {
            y: 0
            x: meter.x0 + index * meter.span / (meter.labels.length - 1) - width / 2
            width: 40
            height: 22
            horizontalAlignment: Text.AlignHCenter
            text: meter.labels[index]
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.SS
            font.weight: Font.Light
        }
    }
    Repeater {
        model: ["L", "R"]
        SCmnLabel {
            x: 10
            y: 28 + index * 24
            width: 24
            height: 20
            verticalAlignment: Text.AlignVCenter
            text: modelData
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.SS
            font.weight: Font.Light
        }
    }
    Canvas {
        id: bars
        x: 0
        y: 28
        width: meter.width
        height: 44
        onPaint: {
            var c = getContext("2d")
            c.clearRect(0, 0, width, height)
            var n = 50, pitch = meter.span / n
            var lit = [meter.cellsLeft, meter.cellsRight]
            for (var row = 0; row < 2; row++) {
                for (var i = 0; i < n; i++) {
                    c.fillStyle = i < lit[row] ? "white" : "#4d4d4d"
                    c.fillRect(meter.x0 + i * pitch + 1, row * 24 + 8, pitch - 3, 4)
                }
            }
        }
    }
    // Drawn again only when another cell lights or goes out
    readonly property int cellsLeft: cells(levelLeft)
    readonly property int cellsRight: cells(levelRight)
    function cells(db) { return Math.floor((position(db) - x0) / (span / 50) + 0.5) }
    onCellsLeftChanged: bars.requestPaint()
    onCellsRightChanged: bars.requestPaint()

    // Only read while the screen is on
    readonly property bool reading: visible && !!net && net.playing && net.lit !== false
    onReadingChanged: if (!reading) { levelLeft = -100; levelRight = -100 }
    property real lastRead: 0
    Timer {
        interval: 60
        repeat: true
        running: meter.reading
        onTriggered: meter.read()
    }
    // Read level-dsp (pmlevel) if there, else netplayd's level
    function read() { readFile("level-dsp", true) }
    // Qt 5.3 keeps every failed request, so reuse the readers
    property var dspReader: null
    property var ownReader: null
    property int readers: 0
    function readFile(name, orElse) {
        if (orElse && !dspReader) { dspReader = new XMLHttpRequest(); readers++ }
        if (!orElse && !ownReader) { ownReader = new XMLHttpRequest(); readers++ }
        var x = orElse ? dspReader : ownReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !meter) return   // page closed meanwhile
            var v = (x.responseText || "").split(" ")
            var l = parseFloat(v[0]), r = parseFloat(v[1])
            if (isNaN(l) || isNaN(r)) { if (orElse) meter.readFile("level", false); return }
            l = Math.max(-100, l)
            r = Math.max(-100, r)
            meter.source = name
            var now = Date.now(), ms = meter.lastRead ? now - meter.lastRead : 60
            meter.lastRead = now
            meter.levelLeft = meter.fall(meter.levelLeft, l, ms)
            meter.levelRight = meter.fall(meter.levelRight, r, ms)
        }
        x.open("GET", net.dir + name + "?r=" + Date.now())
        x.send()
    }
    property string source: ""      // file of the last levels
}
