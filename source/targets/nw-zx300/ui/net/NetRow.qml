import QtQuick 2.3
import "qrc:/parts"
import "../common/ListEdges.js" as Edges

// NW-ZX300 port r16: one list row, laid out as Sony's album list (qrc:/framework/AlbumView.qml):
// 85 px, artwork 84x84 at the left, the title at x 104 in the large size and the line under it
// in the small one, Sony's pressed background and a #333333 separator. `header` rows are Sony's
// category label (small, over separator_sub.png).
Item {
    id: row
    property string title: ""
    property string subtitle: ""
    property string art: ""          // file:// artwork netplayd fetched, or ""
    property string kind: ""         // song, video, album, playlist, artist, …
    property bool header: false
    property bool playing: false     // the row of what is playing now
    // r46: downloaded ("done": the download mark before the line under the title) or waiting to be
    // ("wait": the mark dimmed); made only for such rows (most rows have none)
    property string saved: ""
    signal tapped()
    signal held()      // r24: press and hold opens the row's options
    // r39: rows with options show Sony's context button at the right (as Sony's own lists,
    // qrc:/parts list rows with contextClicked); it opens them as holding the row does
    property bool options: false
    signal context()
    width: 480
    height: header ? 60 : 85

    // ---- category header ----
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

    // ---- item ----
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
        // (r41: no clip: both images fill it, and PreserveAspectCrop crops itself)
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
        // a round mask is not drawn for artists: Sony's list draws every jacket square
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
    // (r41: no chevron for rows that open: every such row has options, so Sony's context button is
    // there instead; the chevron's Canvas was painted on the GUI thread for every row, unseen)
    Rectangle {
        visible: !row.header
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: "#333333"
    }
    MouseArea {
        id: area
        // the finger, for the list's edge glow (ui/common)
        onPressed: Edges.press(area, mouse.y)
        onPositionChanged: Edges.move(area, mouse.y)
        onReleased: Edges.release(area)
        onCanceled: Edges.release(area)
        anchors.fill: parent
        enabled: !row.header
        onClicked: row.tapped()
        onPressAndHold: row.held()
    }
    // Sony's context button: its image 12 px from the right, an 84 px wide touch area
    Image {
        visible: !row.header && row.options
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        source: visible ? (contextArea.pressed ? "qrc:/btn_launch_context_pressed.png" : "qrc:/btn_launch_context_normal.png") : ""
    }
    MouseArea {
        id: contextArea
        // the finger, for the list's edge glow (ui/common)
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
