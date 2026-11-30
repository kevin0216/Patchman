import QtQuick 2.3

// Patchman v1.5's battery indicator (battery outline, white fill, percentage
// inside), restored for the NW-ZX300 port. In the top bar (compact mode) it is
// drawn smaller than in v1.5: body 22 px high instead of 28 (r16; 24 before),
// the percentage at 80% of the volume digits' size. When the charger reports
// Full, the battery says FULL inside instead of 100% (r14). The text is centred
// on its letters, not its line box (r16): caps and digits stand about 0.7 em
// above the baseline, so the line box would put them high.
Item {
    id: indicator
    objectName: "patchmanBatteryIndicator"
    property var batteryModel: null
    property var registeredModel: null
    readonly property bool usable: !!(batteryModel && batteryModel.available)
    readonly property bool animating: usable && visible && batteryModel.charging && batteryModel.percent < 100 && batteryModel.screenOn
    readonly property real level: usable ? batteryModel.percent / 100 : 0
    readonly property bool full: usable && batteryModel.full
    property real sweep: 0
    readonly property real fillFraction: animating ? level + (1 - level) * sweep : level
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    property bool compactMode: false
    property int numberFontSize: 22
    readonly property int compactFontSize: Math.round(numberFontSize * 0.8)
    readonly property real preferredWidth: body.width + terminal.width + (usable && batteryModel.charging ? 19 : 0)
    width: 94
    height: 24

    function syncConsumer() {
        var wanted = visible ? batteryModel : null
        if (registeredModel === wanted) return
        if (registeredModel) registeredModel.release()
        registeredModel = wanted
        if (registeredModel) registeredModel.acquire()
    }
    onVisibleChanged: syncConsumer()
    onBatteryModelChanged: syncConsumer()
    Component.onCompleted: syncConsumer()
    Component.onDestruction: { if (registeredModel) registeredModel.release() }
    onAnimatingChanged: if (!animating) sweep = 0
    // r41: the charging sweep in eighths, 300 ms apart (about 2.7 s round), not an animation: that
    // ran Qt's frame loop at the display rate for as long as the player charged with the screen on
    Timer {
        interval: 300
        repeat: true
        running: indicator.animating
        onTriggered: indicator.sweep = indicator.sweep >= 1 ? 0 : Math.min(1, indicator.sweep + 0.125)
    }
    Item {
        anchors.fill: parent
        visible: indicator.usable
        Canvas {
            objectName: "batteryChargingBolt"
            anchors.right: terminal.left
            anchors.rightMargin: 5
            anchors.verticalCenter: body.verticalCenter
            width: 14
            height: Math.min(indicator.compactMode ? 17 : 16, indicator.height)
            visible: indicator.usable && indicator.batteryModel.charging
            onPaint: {
                var context = getContext("2d")
                context.clearRect(0, 0, width, height)
                context.fillStyle = "white"
                context.beginPath()
                context.moveTo(width * 0.64, 0)
                context.lineTo(width * 0.06, height * 0.57)
                context.lineTo(width * 0.45, height * 0.57)
                context.lineTo(width * 0.32, height)
                context.lineTo(width * 0.96, height * 0.38)
                context.lineTo(width * 0.57, height * 0.38)
                context.closePath()
                context.fill()
            }
        }
        Rectangle {
            id: terminal
            objectName: "batteryLeftTerminal"
            anchors.right: body.left
            anchors.verticalCenter: body.verticalCenter
            width: 3; height: 6
            color: "white"
        }
        Rectangle {
            id: body
            objectName: "batteryBody"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: indicator.compactMode ? Math.max(46, Math.ceil(whiteNumber.implicitWidth) + 10) : 54
            height: Math.min(indicator.compactMode ? 22 : 20, indicator.height)
            radius: 2
            color: "black"
            border.color: "white"
            border.width: 1
            Item {
                id: inside
                anchors.fill: parent
                anchors.margins: 2
                Rectangle {
                    id: fill
                    objectName: "batteryWhiteFill"
                    anchors.right: parent.right
                    height: parent.height
                    width: Math.round(parent.width * indicator.fillFraction)
                    color: "white"
                }
                Text {
                    id: whiteNumber
                    objectName: "batteryPercentText"
                    // centred on the letters: the middle of the cap height on the middle of the box
                    x: Math.round((inside.width - contentWidth) / 2)
                    y: Math.round(inside.height / 2 - baselineOffset + 0.35 * font.pixelSize)
                    text: indicator.usable ? (indicator.full ? "FULL" : indicator.batteryModel.percent + "%") : ""
                    color: "white"
                    font.family: indicator.fontFamily
                    font.pixelSize: indicator.compactMode ? indicator.compactFontSize : 12
                    font.weight: Font.Normal
                    renderType: Text.NativeRendering
                }
                Item {
                    objectName: "batteryTextClip"
                    anchors.right: parent.right
                    height: parent.height
                    width: fill.width
                    clip: true
                    Text {
                        // Keep both glyph runs at exactly the same position.
                        x: whiteNumber.x - (inside.width - parent.width)
                        y: whiteNumber.y
                        text: whiteNumber.text
                        color: "black"
                        font: whiteNumber.font
                        renderType: Text.NativeRendering
                    }
                }
            }
        }
    }
}
