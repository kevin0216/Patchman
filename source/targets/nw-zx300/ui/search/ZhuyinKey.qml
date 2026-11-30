import QtQuick 2.3

// A key of Patchman's Zhuyin keyboard, in the colours of Sony's 12-key
// keyboard (black, grey grid lines, white label); with `framed`, a button in
// Sony's standard button frame (btn_default, as GeneralSimpleButton).
Item {
    id: key
    property string label: ""
    property int labelSize: 28
    property bool framed: false
    property string glyph: ""          // "backspace": drawn (the player's fonts have no ⌫)
    property string sonyImages: "qrc:/"
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    signal tapped()
    readonly property bool pressed: area.pressed

    Rectangle {
        anchors.fill: parent
        visible: !key.framed
        color: key.pressed ? "#3a3a3a" : "black"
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
        anchors.centerIn: parent
        width: 34
        height: 24
        visible: key.glyph === "backspace"
        onPaint: {
            var g = getContext("2d")
            g.clearRect(0, 0, width, height)
            g.strokeStyle = "white"
            g.lineWidth = 2
            g.beginPath()
            g.moveTo(10, 1); g.lineTo(33, 1); g.lineTo(33, 23); g.lineTo(10, 23); g.lineTo(1, 12); g.closePath()
            g.stroke()
            g.beginPath()
            g.moveTo(16, 7); g.lineTo(26, 17); g.moveTo(26, 7); g.lineTo(16, 17)
            g.stroke()
        }
    }
    Text {
        anchors.centerIn: parent
        visible: key.glyph === ""
        text: key.label
        color: "white"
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
