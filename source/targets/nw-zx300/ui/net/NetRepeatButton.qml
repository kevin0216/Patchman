import QtQuick 2.3

// NW-ZX300 port r33 (r39: a file of its own, for Now Playing and the mini player): repeat, drawn as
// Patchman draws it on Sony's player screen (source/src/ui/controls/RepeatButton.qml: a rectangular
// loop, "1" for one song; white when on, dimmed when off). Off → all → one (NetState.cycleRepeat).
Item {
    id: button
    property var net: null
    readonly property int mode: net ? net.repeatMode : 0
    width: 65
    height: 110
    Canvas {
        id: icon
        anchors.fill: parent
        onPaint: {
            var c = getContext("2d")
            var pressed = area.pressed
            var mode = button.mode
            c.clearRect(0, 0, width, height)
            c.save(); c.translate(15, 45)
            c.beginPath(); c.rect(0, 0, 33, 24); c.clip()
            c.strokeStyle = "white"; c.fillStyle = "white"
            c.globalAlpha = mode ? 1 : (pressed ? 113 / 255 : 77 / 255)
            c.lineWidth = pressed ? 2.5 : 2
            c.lineCap = "round"; c.lineJoin = "round"
            c.beginPath()
            c.moveTo(3, 12); c.lineTo(3, 4); c.lineTo(30, 4)
            c.moveTo(26, 0); c.lineTo(30, 4); c.lineTo(26, 8)
            c.moveTo(30, 12); c.lineTo(30, 20); c.lineTo(3, 20)
            c.moveTo(7, 16); c.lineTo(3, 20); c.lineTo(7, 24)
            c.stroke()
            if (mode === 1) {
                c.font = "bold 12px sans-serif"; c.textAlign = "center"; c.textBaseline = "middle"
                c.fillText("1", 16.5, 12)
            }
            c.restore()
        }
    }
    onModeChanged: icon.requestPaint()
    MouseArea {
        id: area
        anchors.fill: parent
        onPressedChanged: icon.requestPaint()
        onClicked: if (button.net) button.net.cycleRepeat()
    }
}
