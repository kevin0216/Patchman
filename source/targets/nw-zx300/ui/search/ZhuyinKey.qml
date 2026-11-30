import QtQuick 2.3

// A key of Patchman's Zhuyin keyboard, in the colours of Sony's 12-key
// keyboard (black, grey grid lines, white label); with `framed`, a button in
// Sony's standard button frame (btn_default, as GeneralSimpleButton).
// r42: drawn keys for the globe (the next keyboard), shift and space; `on` lights a key
// (shift held, caps lock).
Item {
    id: key
    property string label: ""
    property int labelSize: 28
    property bool framed: false
    property bool on: false
    property string glyph: ""          // "backspace", "globe", "shift", "space": drawn (the player's fonts have none of them)
    property string sonyImages: "qrc:/"
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    signal tapped()
    readonly property bool pressed: area.pressed
    readonly property color ink: key.on ? "black" : "white"
    onGlyphChanged: drawn.requestPaint()

    Rectangle {
        anchors.fill: parent
        visible: !key.framed
        color: key.pressed ? "#3a3a3a" : key.on ? "#dcdcdc" : "black"
        border.width: 1
        border.color: "#333333"
    }
    BorderImage {
        id: frame
        anchors.fill: parent
        anchors.margins: 2
        visible: key.framed
        source: !key.framed ? "" : key.sonyImages + (key.pressed ? "btn_default_pressed.png" : "btn_default_normal.png")
        border { left: 10; top: 10; right: 10; bottom: 10 }
        horizontalTileMode: BorderImage.Stretch
        verticalTileMode: BorderImage.Stretch
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        visible: key.framed && frame.status !== BorderImage.Ready
        radius: 6
        color: key.pressed ? "#333333" : "#1a1a1a"
        border.width: 1
        border.color: "#4d4d4d"
    }
    Canvas {
        id: drawn
        anchors.centerIn: parent
        width: 36
        height: 28
        visible: key.glyph !== ""
        property color ink: key.ink
        onInkChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        onPaint: {
            var g = getContext("2d")
            g.clearRect(0, 0, width, height)
            g.strokeStyle = ink
            g.lineWidth = 2
            g.beginPath()
            if (key.glyph === "backspace") {
                g.moveTo(11, 3); g.lineTo(34, 3); g.lineTo(34, 25); g.lineTo(11, 25); g.lineTo(2, 14); g.closePath()
                g.moveTo(17, 9); g.lineTo(27, 19); g.moveTo(27, 9); g.lineTo(17, 19)
            } else if (key.glyph === "globe") {
                g.arc(18, 14, 12, 0, Math.PI * 2, false)
                g.moveTo(6, 14); g.lineTo(30, 14)
                g.moveTo(8, 8); g.lineTo(28, 8)
                g.moveTo(8, 20); g.lineTo(28, 20)
                g.moveTo(18, 2); g.quadraticCurveTo(8, 14, 18, 26)
                g.moveTo(18, 2); g.quadraticCurveTo(28, 14, 18, 26)
            } else if (key.glyph === "shift") {
                g.moveTo(18, 2); g.lineTo(32, 15); g.lineTo(24, 15); g.lineTo(24, 26)
                g.lineTo(12, 26); g.lineTo(12, 15); g.lineTo(4, 15); g.closePath()
            } else if (key.glyph === "space") {
                g.moveTo(4, 14); g.lineTo(4, 21); g.lineTo(32, 21); g.lineTo(32, 14)
            }
            g.stroke()
        }
    }
    Text {
        anchors.centerIn: parent
        visible: key.glyph === ""
        text: key.label
        color: key.enabled ? key.ink : "#666666"
        font.family: key.fontFamily
        font.pixelSize: key.labelSize
        font.weight: key.framed ? Font.Light : Font.Normal
    }
    MouseArea {
        id: area
        anchors.fill: parent
        onClicked: key.tapped()
    }
}
