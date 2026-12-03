import QtQuick 2.3
import "qrc:/parts"
import "../common/ListEdges.js" as Edges

// Nextman r45: a list row of the Cassette Screen page in Sony's style: an optional radio dot (88 px,
// Sony's own images), an optional tape picture, a title and, under it, a value in Sony's second text
// colour; Sony's pressed background and sub separator; `tapped` on a tap.
Item {
    id: row
    property string title
    property string value
    property string picture: ""          // a tape image (drawn 120 x 72)
    property bool radio: false
    property bool chosen: false
    readonly property bool down: area.pressed
    signal tapped()
    width: 480
    height: picture.length ? 96 : 84
    readonly property int textX: 20 + (radio ? 68 : 0) + (picture.length ? 136 : 0)
    Image {
        anchors.fill: parent
        visible: area.pressed
        source: "qrc:/list_full_pressed.png"
    }
    Image {
        visible: row.radio
        width: 88; height: 88
        anchors.verticalCenter: parent.verticalCenter
        source: "qrc:/btn_radio_" + (row.chosen ? "on" : "off") + "_" + (row.down ? "pressed" : "normal") + "_88.png"
    }
    Image {
        objectName: "cassetteRowPicture"
        visible: row.picture.length > 0
        x: 20 + (row.radio ? 68 : 0)
        width: 120; height: 72
        anchors.verticalCenter: parent.verticalCenter
        sourceSize: Qt.size(120, 72)
        asynchronous: true
        source: row.picture
    }
    SCmnLabel {
        x: row.textX
        width: 460 - x
        height: row.value.length ? row.height / 2 : row.height
        verticalAlignment: row.value.length ? Text.AlignBottom : Text.AlignVCenter
        text: row.title
        elide: Text.ElideRight
        color: viewstyle.textcolor.L1
        font.pixelSize: viewstyle.textsize.L
        font.weight: Font.Light
    }
    SCmnLabel {
        visible: row.value.length > 0
        x: row.textX
        y: row.height / 2
        width: 460 - x
        height: row.height / 2
        verticalAlignment: Text.AlignTop
        text: row.value
        elide: Text.ElideRight
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Light
    }
    Image {
        anchors.bottom: parent.bottom
        source: "qrc:/assets/images/separator_sub2.png"
    }
    MouseArea {
        id: area
        anchors.fill: parent
        onClicked: row.tapped()
        // the finger, for the list's edge glow (ui/common)
        onPressed: Edges.press(area, mouse.y)
        onPositionChanged: Edges.move(area, mouse.y)
        onReleased: Edges.release(area)
        onCanceled: Edges.release(area)
    }
}
