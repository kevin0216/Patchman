import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"

// NW-ZX300 port r39: a digital level meter for the network player's Now Playing, drawn as Sony's
// player draws its own (MusicPlayerDigitalLevelMeter: the scale -∞ -40 -30 -20 -10 -5 0 evenly
// spaced, an L and an R row of short segments, lit white up to the level). Sony's meter is fed by
// its audio analyzer while its own screen shows it; this one reads the same analyzer's peaks
// through Patchman's pmlevel (<dir>level-dsp: after Sony's sound processing) or, without them,
// netplayd's own (<dir>level: before it), "L R" in dBFS in step with the sound, while it is shown
// and something plays. The reading rises at once and falls back at 20 dB a second.
Item {
    id: meter
    objectName: "patchmanNetMeter"
    property var net: null
    property real levelLeft: -100      // dBFS, as drawn (Item has left/right)
    property real levelRight: -100
    width: 480
    height: 72

    readonly property var marks: [-60, -40, -30, -20, -10, -5, 0]   // -60 stands for -∞
    readonly property var labels: ["-∞", "-40", "-30", "-20", "-10", "-5", "0"]
    readonly property real x0: 40
    readonly property real span: 400
    // where a level falls on the scale (piecewise, as the evenly spaced labels are)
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
            var levels = [meter.position(meter.levelLeft), meter.position(meter.levelRight)]
            for (var row = 0; row < 2; row++) {
                for (var i = 0; i < n; i++) {
                    var sx = meter.x0 + i * pitch
                    c.fillStyle = sx + pitch / 2 <= levels[row] ? "white" : "#4d4d4d"
                    c.fillRect(sx + 1, row * 24 + 8, pitch - 3, 4)
                }
            }
        }
    }
    onLevelLeftChanged: bars.requestPaint()
    onLevelRightChanged: bars.requestPaint()

    // r49: not with the screen off (net.lit): it read 16 times a second and redrew for no one
    readonly property bool reading: visible && !!net && net.playing && net.lit !== false
    onReadingChanged: if (!reading) { levelLeft = -100; levelRight = -100 }
    property real lastRead: 0
    Timer {
        interval: 60
        repeat: true
        running: meter.reading
        onTriggered: meter.read()
    }
    // r39: the levels after Sony's sound processing (level-dsp, from pmlevel: what the DAC gets, as
    // Sony's own meters show it) while there are any; else netplayd's own (level: before it)
    function read() { readFile("level-dsp", true) }
    // r42: two request objects, opened again for each read (level-dsp, and level when it is not
    // there): Qt 5.3 keeps every XMLHttpRequest whose read fails for good, and level-dsp is missing
    // whenever the sound does not go through Sony's sound service: a new one each read added up
    // to 16 a second. `readers`: request objects made (tests)
    property var dspReader: null
    property var ownReader: null
    property int readers: 0
    function readFile(name, orElse) {
        if (orElse && !dspReader) { dspReader = new XMLHttpRequest(); readers++ }
        if (!orElse && !ownReader) { ownReader = new XMLHttpRequest(); readers++ }
        var x = orElse ? dspReader : ownReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !meter) return   // (gone since: its page closed)
            var v = (x.responseText || "").split(" ")
            var l = parseFloat(v[0]), r = parseFloat(v[1])
            if (isNaN(l) || isNaN(r)) { if (orElse) meter.readFile("level", false); return }
            // (r42, owner: the levels as they are; r41 took YouTube's loudness normalisation off them)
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
    property string source: ""      // the file the levels came from last
}
