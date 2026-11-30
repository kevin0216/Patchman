import QtQuick 2.3

// NW-ZX300 port r33 (r39: a file of its own, for Now Playing and the mini player): shuffle, drawn as
// Patchman draws it on Sony's player screen (source/src/ui/controls/ShuffleButton.qml: crossed
// arrows; white when on, dimmed when off). r34: Sony's own images (btn_audio_play_…shuffle_…) are an
// older style Patchman replaces.
Item {
    id: button
    property var net: null
    readonly property bool on: !!net && net.shuffle
    width: 65
    height: 110
    Canvas {
        id: icon
        anchors.fill: parent
        onPaint: {
            var c = getContext("2d")
            var pressed = area.pressed
            c.clearRect(0, 0, width, height)
            c.save()
            c.translate(18, 40)
            c.beginPath(); c.rect(0, 0, 32, 26); c.clip()
            c.strokeStyle = "white"
            c.globalAlpha = button.on ? 1 : (pressed ? 113 / 255 : 77 / 255)
            c.lineWidth = pressed ? 2.5 : 2
            c.lineCap = "round"; c.lineJoin = "round"
            c.beginPath()
            c.moveTo(1, 5.5); c.lineTo(8, 5.5); c.bezierCurveTo(14, 5.5, 18, 20.5, 24, 20.5); c.lineTo(30, 20.5)
            c.moveTo(26, 16.5); c.lineTo(30, 20.5); c.lineTo(26, 24.5)
            c.moveTo(1, 20.5); c.lineTo(8, 20.5); c.bezierCurveTo(14, 20.5, 18, 5.5, 24, 5.5); c.lineTo(30, 5.5)
            c.moveTo(26, 1.5); c.lineTo(30, 5.5); c.lineTo(26, 9.5)
            c.stroke(); c.restore()
        }
    }
    onOnChanged: icon.requestPaint()
    MouseArea {
        id: area
        anchors.fill: parent
        onPressedChanged: icon.requestPaint()
        onClicked: if (button.net) button.net.setShuffle(!button.on)
    }
}
