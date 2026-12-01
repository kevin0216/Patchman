import QtQuick 2.3
import "qrc:/parts"
import "../common/ListEdges.js" as Edges

// 84 px Sony-style row for Add a card
Item {
    id: row
    property string title
    property string value
    property bool dim: false
    property int leftInset: 0
    property int rightInset: 0
    property bool tappable: true
    property color valueColor: viewstyle.textcolor.L2
    readonly property bool down: area.pressed
    signal tapped()
    width: 480
    height: value.length ? Math.max(84, 42 + valueLabel.contentHeight + 12) : 84
    Image {
        anchors.fill: parent
        visible: area.pressed && !row.dim && row.tappable
        source: "qrc:/list_full_pressed.png"
    }
    SCmnLabel {
        objectName: "patchmanNfcListRowTitle"
        x: 20 + row.leftInset
        width: 440 - row.leftInset - row.rightInset
        height: row.value.length ? 42 : 84
        verticalAlignment: row.value.length ? Text.AlignBottom : Text.AlignVCenter
        text: row.title
        elide: Text.ElideRight
        color: viewstyle.textcolor.L1
        opacity: row.dim ? 0.4 : 1
        font.pixelSize: viewstyle.textsize.L
        font.weight: Font.Light
    }
    SCmnLabel {
        id: valueLabel
        objectName: "patchmanNfcListRowValue"
        visible: row.value.length > 0
        x: 20 + row.leftInset
        y: 42
        width: 440 - row.leftInset - row.rightInset
        verticalAlignment: Text.AlignTop
        text: row.value
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        color: row.valueColor
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Light
    }
    Image {
        anchors.bottom: parent.bottom
        source: "qrc:/assets/images/separator_sub2.png"
    }
    MouseArea {
        id: area
        // finger position for the edge glow (ui/common)
        onPressed: Edges.press(area, mouse.y)
        onPositionChanged: Edges.move(area, mouse.y)
        onReleased: Edges.release(area)
        onCanceled: Edges.release(area)
        anchors.fill: parent
        enabled: !row.dim && row.tappable
        onClicked: row.tapped()
    }
}
