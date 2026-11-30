import QtQuick 2.3
import "qrc:/parts"
import "../btrx"
import "NetText.js" as Tn

// NW-ZX300 port r16: the strip at the bottom of the YouTube Music and DLNA pages while the network
// player has something (where Sony's mini player sits): artwork, title and artist, play/pause.
// Tapping it opens the Now Playing view.
Rectangle {
    id: bar
    objectName: "patchmanNetNowBar"
    property var net: null
    property string themeDir: "file:/opt2/appresouce/"
    signal tapped()
    width: 480
    height: 96
    color: "#1a1a1a"
    Rectangle { width: parent.width; height: 1; color: "#333333" }
    Image {
        anchors.fill: parent
        visible: area.pressed
        source: "qrc:/list_full_pressed.png"
    }
    MouseArea { id: area; anchors.fill: parent; onClicked: bar.tapped() }
    Item {
        id: jacket
        x: 12
        anchors.verticalCenter: parent.verticalCenter
        width: 72
        height: 72
        clip: true
        Image {
            anchors.fill: parent
            source: "qrc:/ic_music_library_list_substitute_jacket_picture.png"
            visible: cover.status !== Image.Ready
        }
        Image {
            id: cover
            anchors.fill: parent
            source: bar.net ? bar.net.art : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            sourceSize.width: 144
        }
    }
    Column {
        x: 100
        anchors.verticalCenter: parent.verticalCenter
        width: 280
        SCmnLabel {
            width: parent.width
            elide: Text.ElideRight
            text: (bar.net ? (bar.net.title || (bar.net.st === "loading" ? Tn.t("Loading…") : "")) : "") + viewstyle.empty_string
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.M
            font.weight: Font.Light
        }
        SCmnLabel {
            width: parent.width
            elide: Text.ElideRight
            text: (bar.net ? (bar.net.st === "error" ? Tn.tm(bar.net.message) : bar.net.artist) : "") + viewstyle.empty_string
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }
    }
    TransportButton {
        objectName: "patchmanNetBarPlay"
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        size: 76
        glyph: bar.net && bar.net.playing ? "pause" : "play"
        normalSource: bar.themeDir + (bar.net && bar.net.playing ? "btn_audio_pause_normal.png" : "btn_audio_play_normal.png")
        pressedSource: bar.themeDir + (bar.net && bar.net.playing ? "btn_audio_pause_pressed.png" : "btn_audio_play_pressed.png")
        onTapped: bar.net.toggle()
    }
}
