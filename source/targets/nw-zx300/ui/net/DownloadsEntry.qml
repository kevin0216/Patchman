import QtQuick 2.3
import "qrc:/parts"
import "NetText.js" as Tn

// Home row to the downloaded songs, with count and size
Item {
    id: entry
    objectName: "patchmanNetDownloadsEntry"
    property int songs: 0
    property int mb: 0
    signal tapped()
    width: 480
    height: 85
    Image { anchors.fill: parent; visible: area.pressed; source: "qrc:/list_full_pressed.png" }
    DownloadMark { x: 26; anchors.verticalCenter: parent.verticalCenter }
    SCmnLabel {
        id: title
        x: 104
        y: 8
        width: 340
        height: 36
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: Tn.t("Downloads") + viewstyle.empty_string
        color: viewstyle.textcolor.L1
        font.pixelSize: viewstyle.textsize.L
        font.weight: Font.Light
    }
    SCmnLabel {
        objectName: "patchmanNetDownloadsEntryCount"
        x: 104
        anchors.top: title.bottom
        width: 340
        height: 32
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: (entry.songs > 0 ? Tn.t(entry.songs === 1 ? "1 song · %1 MB" : "%1 songs · %2 MB", entry.songs === 1 ? entry.mb : entry.songs, entry.mb)
               : Tn.t("No downloads yet")) + viewstyle.empty_string
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Light
    }
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
    MouseArea { id: area; objectName: "patchmanNetDownloadsEntryArea"; anchors.fill: parent; onClicked: entry.tapped() }
}
