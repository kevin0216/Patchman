import QtQuick 2.3

// A button for the Bluetooth receiver panel, drawn like Sony's own:
//   * with `normalSource`/`pressedSource`, the player's own button images (the
//     Now Playing transport buttons, from Walkman One's theme folder);
//   * with `framed`, Sony's standard button frame (btn_default, as
//     GeneralSimpleButton) around `iconSource`.
// When an image is missing, a glyph is drawn instead: play | pause | prev |
// next | plus | minus. Qt 5.3.
Item {
    id: button
    property real size: 72
    property string glyph: "play"
    property url normalSource: ""
    property url pressedSource: ""
    property bool framed: false
    property url iconSource: ""
    property color glyphColor: "white"
    signal tapped()
    width: size
    height: size
    readonly property bool pressed: area.pressed
    readonly property bool imageShown: normalImage.status === Image.Ready
    onGlyphChanged: art.requestPaint()
    onImageShownChanged: art.requestPaint()

    // Sony's standard button frame.
    BorderImage {
        id: frame
        visible: button.framed
        anchors.fill: parent
        source: !button.framed ? "" : button.pressed ? "qrc:/btn_default_pressed.png" : "qrc:/btn_default_normal.png"
        border { left: 10; top: 10; right: 10; bottom: 10 }
        horizontalTileMode: BorderImage.Stretch
        verticalTileMode: BorderImage.Stretch
    }
    Rectangle {
        anchors.fill: parent
        visible: button.framed && frame.status !== BorderImage.Ready
        radius: 6
        color: button.pressed ? "#333333" : "#1a1a1a"
        border.width: 1
        border.color: "#4d4d4d"
    }
    Image {
        id: icon
        anchors.centerIn: parent
        visible: button.framed && status === Image.Ready
        source: button.framed ? button.iconSource : ""
    }

    // The player's own button images, scaled to the button.
    Image {
        id: normalImage
        anchors.fill: parent
        visible: !button.framed && status === Image.Ready && !(button.pressed && pressedImage.status === Image.Ready)
        source: button.framed ? "" : button.normalSource
        fillMode: Image.PreserveAspectFit
        smooth: true
    }
    Image {
        id: pressedImage
        anchors.fill: parent
        visible: !button.framed && button.pressed && status === Image.Ready
        source: button.framed ? "" : button.pressedSource
        fillMode: Image.PreserveAspectFit
        smooth: true
    }

    // Fallback glyph.
    Canvas {
        id: art
        anchors.fill: parent
        visible: button.framed ? icon.status !== Image.Ready : !button.imageShown
        onVisibleChanged: if (visible) requestPaint()
        onPaint: {
            var g = getContext("2d")
            var s = Math.min(width, height), c = s / 2, u = s / 10
            g.clearRect(0, 0, width, height)
            g.save()
            g.translate((width - s) / 2, (height - s) / 2)
            if (!button.framed) {
                g.strokeStyle = button.pressed ? "#ffffff" : "#5a5a5a"
                g.lineWidth = Math.max(2, s / 40)
                g.beginPath()
                g.arc(c, c, c - g.lineWidth, 0, Math.PI * 2, false)
                g.stroke()
            }
            g.fillStyle = button.glyphColor
            g.strokeStyle = button.glyphColor
            g.lineWidth = Math.max(2, s / 24)
            function triangle(x, dir) {
                g.beginPath()
                g.moveTo(x, c - 1.6 * u)
                g.lineTo(x + dir * 2.4 * u, c)
                g.lineTo(x, c + 1.6 * u)
                g.closePath()
                g.fill()
            }
            if (button.glyph === "play") {
                triangle(c - 0.9 * u, 1)
            } else if (button.glyph === "pause") {
                g.fillRect(c - 1.3 * u, c - 1.6 * u, 0.9 * u, 3.2 * u)
                g.fillRect(c + 0.4 * u, c - 1.6 * u, 0.9 * u, 3.2 * u)
            } else if (button.glyph === "next") {
                triangle(c - 1.6 * u, 1)
                g.fillRect(c + 0.9 * u, c - 1.6 * u, 0.6 * u, 3.2 * u)
            } else if (button.glyph === "prev") {
                triangle(c + 1.6 * u, -1)
                g.fillRect(c - 1.5 * u, c - 1.6 * u, 0.6 * u, 3.2 * u)
            } else {
                g.beginPath()
                g.moveTo(c - 1.4 * u, c)
                g.lineTo(c + 1.4 * u, c)
                if (button.glyph === "plus") {
                    g.moveTo(c, c - 1.4 * u)
                    g.lineTo(c, c + 1.4 * u)
                }
                g.stroke()
            }
            g.restore()
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        onClicked: button.tapped()
        onPressedChanged: if (art.visible) art.requestPaint()
    }
}
