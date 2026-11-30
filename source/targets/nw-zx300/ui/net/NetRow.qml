import QtQuick 2.3
import "qrc:/parts"
import "../common/ListEdges.js" as Edges

// List row, laid out as Sony's album list
Item {
    id: row
    property string title: ""
    property string subtitle: ""
    property string art: ""          // file:// artwork from netplayd, or ""
    property string kind: ""         // song, video, album, playlist, artist, ...
    property bool header: false
    property bool playing: false     // row of the playing song
    // download mark: "done" or "wait" (dimmed)
    property string saved: ""
    signal tapped()
    signal held()      // press and hold for the options
    // If the row has options, then show Sony's context button
    property bool options: false
    signal context()
    width: 480
    height: header ? 60 : 85

    // Category header
    SCmnLabel {
        visible: row.header
        x: 20
        width: 440
        anchors.bottom: headerLine.top
        anchors.bottomMargin: 4
        text: row.title
        elide: Text.ElideRight
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Normal
    }
    Image {
        id: headerLine
        visible: row.header
        anchors.bottom: parent.bottom
        source: "qrc:/assets/images/separator_sub.png"
    }

    // Item
    Image {
        anchors.fill: parent
        visible: !row.header && area.pressed
        source: "qrc:/list_full_pressed.png"
    }
    Item {
        id: jacket
        visible: !row.header
        width: 84
        height: 84
        // no clip needed, PreserveAspectCrop crops itself
        Image {
            anchors.fill: parent
            source: "qrc:/ic_music_library_list_substitute_jacket_picture.png"
            visible: cover.status !== Image.Ready
        }
        Image {
            id: cover
            anchors.fill: parent
            source: row.art
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            sourceSize.width: 168
        }
        // Artists stay square too (like Sony's list)
    }
    SCmnLabel {
        id: titleLabel
        visible: !row.header
        x: 104
        y: row.subtitle.length ? 8 : 0
        width: row.options ? 292 : 340
        height: row.subtitle.length ? 36 : row.height
        text: row.title
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
        color: viewstyle.textcolor.L1
        font.pixelSize: viewstyle.textsize.L
        font.weight: row.playing ? Font.Normal : Font.Light
    }
    Loader {
        objectName: "patchmanNetRowSaved"
        active: !row.header && row.saved !== ""
        x: 104
        y: row.subtitle.length ? titleLabel.y + titleLabel.height + 7 : row.height - 26
        sourceComponent: DownloadMark { size: 18; color: viewstyle.textcolor.L2; filled: row.saved === "done" }
    }
    SCmnLabel {
        visible: !row.header && row.subtitle.length > 0
        x: row.saved !== "" ? 128 : 104
        anchors.top: titleLabel.bottom
        width: (row.options ? 292 : 340) - (x - 104)
        height: 32
        text: row.subtitle
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Light
    }
    // No chevron, the context button takes its place
    Rectangle {
        visible: !row.header
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: "#333333"
    }
    MouseArea {
        id: area
        // finger for the list's edge glow (ui/common)
        onPressed: Edges.press(area, mouse.y)
        onPositionChanged: Edges.move(area, mouse.y)
        onReleased: Edges.release(area)
        onCanceled: Edges.release(area)
        anchors.fill: parent
        enabled: !row.header
        onClicked: row.tapped()
        onPressAndHold: row.held()
    }
    // Sony's context button (image 12 px from the right, 84 px touch area)
    Image {
        visible: !row.header && row.options
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        source: visible ? (contextArea.pressed ? "qrc:/btn_launch_context_pressed.png" : "qrc:/btn_launch_context_normal.png") : ""
    }
    MouseArea {
        id: contextArea
        // finger for the list's edge glow (ui/common)
        onPressed: Edges.press(contextArea, mouse.y)
        onPositionChanged: Edges.move(contextArea, mouse.y)
        onReleased: Edges.release(contextArea)
        onCanceled: Edges.release(contextArea)
        objectName: "patchmanNetRowContext"
        visible: !row.header && row.options
        anchors.right: parent.right
        width: 84
        height: parent.height
        onClicked: row.context()
    }
}
