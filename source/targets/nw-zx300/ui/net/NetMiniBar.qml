import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "../btrx"

// Network player mini bar, laid over Sony's
Item {
    id: bar
    objectName: "patchmanNetMiniBar"
    property var net: null
    property string themeDir: "file:/opt2/appresouce/"
    readonly property bool youtube: !!net && net.src === "yt"
    readonly property bool withTitle: height > 120
    anchors.fill: parent

    signal openPlayer()
    // Swipe up anywhere or tap the title to open the player
    MouseArea {
        id: area
        objectName: "patchmanNetMiniArea"
        anchors.fill: parent
        drag.target: pull
        drag.axis: Drag.YAxis
        drag.minimumY: -400
        drag.maximumY: 0
        drag.filterChildren: true
        property bool fired: false
        function settle() { pull.y = 0; fired = false }
        onPressed: fired = false
        onReleased: settle()
        onCanceled: settle()
        Item {
            id: pull
            onYChanged: if (y < -30 && !area.fired) { area.fired = true; bar.openPlayer() }
        }
        // Take presses on empty space (else they reach Sony's bar)
        MouseArea {
            anchors.fill: parent
            onClicked: if (!area.fired && bar.withTitle && mouse.y < bar.height - 110) bar.openPlayer()
        }
        Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
        Image {
            id: background
            width: sourceSize.width
            height: sourceSize.height
            anchors { bottom: parent.bottom; left: parent.left }
            visible: bar.withTitle
            source: "qrc:/panel_controller_background.png"
        }
        SCmnMarquee {
            id: titleText
            objectName: "patchmanNetMiniTitle"
            width: 480
            height: 37
            y: bar.height - (background.height > 0 ? background.height : bar.height) + 7
            anchors.horizontalCenter: parent.horizontalCenter
            pixelSize: viewstyle.textsize.L
            fontColor: viewstyle.textcolor.L1
            fontWeight: Font.Normal
            visible: bar.visible && bar.withTitle
            isUseMarquee: true
            left_mask_image_path: "qrc:/ic_audio_play_album_area_mask_left.png"
            right_mask_image_path: "qrc:/ic_audio_play_album_area_mask_right.png"
            onVisibleChanged: isUseMarquee = visible
        }
        readonly property string title: net ? net.title : ""
        onTitleChanged: titleText.setMainText(title)
        Component.onCompleted: titleText.setMainText(title)

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 110
            color: viewstyle.bgcolor.D1
        }
        Row {
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            NetShuffleButton {
                objectName: "patchmanNetMiniShuffle"
                visible: bar.youtube
                net: bar.net
            }
            Row {
                spacing: 10
                TransportButton {
                    objectName: "patchmanNetMiniPrev"
                    size: 110
                    glyph: "prev"
                    normalSource: bar.themeDir + "btn_audio_previous_track_normal.png"
                    pressedSource: bar.themeDir + "btn_audio_previous_track_pressed.png"
                    onTapped: bar.net.prev()
                }
                TransportButton {
                    objectName: "patchmanNetMiniPlay"
                    size: 110
                    glyph: bar.net && bar.net.playing ? "pause" : "play"
                    normalSource: bar.themeDir + (bar.net && bar.net.playing ? "btn_audio_pause_normal.png" : "btn_audio_play_normal.png")
                    pressedSource: bar.themeDir + (bar.net && bar.net.playing ? "btn_audio_pause_pressed.png" : "btn_audio_play_pressed.png")
                    onTapped: bar.net.toggle()
                    NetLoadingMark {
                        anchors.centerIn: parent
                        net: bar.net
                    }
                }
                TransportButton {
                    objectName: "patchmanNetMiniNext"
                    size: 110
                    glyph: "next"
                    normalSource: bar.themeDir + "btn_audio_next_track_normal.png"
                    pressedSource: bar.themeDir + "btn_audio_next_track_pressed.png"
                    onTapped: bar.net.next()
                }
            }
            NetRepeatButton {
                objectName: "patchmanNetMiniRepeat"
                visible: bar.youtube
                net: bar.net
            }
        }
    }
}
