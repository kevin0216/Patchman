import QtQuick 2.3
import "qrc:/parts"
import "ListEdges.js" as Edges

// Nextman r45: a list row in Sony's style for Nextman's settings pages (Parametric EQ, Sorting
// Options): an optional radio dot (Sony's own 88 px images), a title (up to `lines` lines) and,
// under it, an optional value in Sony's second text colour; Sony's pressed background and sub
// separator; untouchable while not enabled, and dimmed while `dimmed` (by default the same: a page
// busy for a moment keeps its rows as they are); `tapped` on a tap. The finger goes to the
// list's edge glow (ListEdges.js), as Sony's rows report it to Sony's lists.
Item {
    id: row
    property string title
    property string value
    property bool radio: false
    property bool chosen: false
    property int lines: 1
    property bool dimmed: !enabled
    readonly property bool down: area.pressed
    signal tapped()
    width: 480
    height: Math.max(84, titleText.height + (value.length ? valueText.height : 0) + 28)
    opacity: dimmed ? 0.4 : 1
    readonly property int textX: 20 + (radio ? 68 : 0)
    Image {
        anchors.fill: parent
        visible: area.pressed
        source: "qrc:/list_full_pressed.png"
    }
    Image {
        objectName: "choiceRowRadio"
        visible: row.radio
        width: 88; height: 88
        anchors.verticalCenter: parent.verticalCenter
        source: "qrc:/btn_radio_" + (row.chosen ? "on" : "off") + "_" + (row.down ? "pressed" : "normal") + "_88.png"
    }
    Column {
        x: row.textX
        width: 460 - x
        anchors.verticalCenter: parent.verticalCenter
        SCmnLabel {
            id: titleText
            objectName: "choiceRowTitle"
            width: parent.width
            text: row.title
            wrapMode: row.lines > 1 ? Text.WrapAnywhere : Text.NoWrap
            maximumLineCount: row.lines
            elide: Text.ElideRight
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.L
            font.weight: Font.Light
        }
        SCmnLabel {
            id: valueText
            objectName: "choiceRowValue"
            visible: row.value.length > 0
            width: parent.width
            text: row.value
            elide: Text.ElideRight
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }
    }
    Image {
        anchors.bottom: parent.bottom
        source: "qrc:/assets/images/separator_sub2.png"
    }
    MouseArea {
        id: area
        anchors.fill: parent
        onClicked: row.tapped()
        onPressed: Edges.press(area, mouse.y)
        onPositionChanged: Edges.move(area, mouse.y)
        onReleased: Edges.release(area)
        onCanceled: Edges.release(area)
    }
}
