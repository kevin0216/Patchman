import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "../wifi"
import "NetText.js" as Tn

// No Wi-Fi notice over the network player's pages
Item {
    id: cover
    objectName: "patchmanNetNoWifi"
    signal openWifi()
    signal connectedAgain()
    signal openDownloads()
    property bool downloads: false
    property int downloadsSongs: 0
    property int downloadsMb: 0
    property real bottomInset: 0
    property alias wifi: state
    // Sit under the page's title (Sony's ScreenTitleArea)
    property Item title: null
    function findTitle() {
        var k = parent ? parent.children : []
        for (var i = 0; i < k.length; i++) if (k[i] !== cover && k[i].titleText !== undefined) { title = k[i]; return }
    }
    Component.onCompleted: findTitle()
    onParentChanged: findTitle()
    y: title ? title.y + title.height : 0
    width: parent ? parent.width : 480
    height: parent ? parent.height - y - bottomInset : 0
    z: 16
    WifiState { id: state; active: !!cover.parent && cover.parent.visible }
    readonly property bool shown: state.installed && !state.connected
    property bool wasConnected: false
    Connections {
        target: state
        onConnectedChanged: {
            if (state.connected && cover.wasConnected === false) cover.connectedAgain()
            cover.wasConnected = state.connected
        }
    }
    visible: shown
    Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
    MouseArea { anchors.fill: parent }    // rows under it take nothing
    DownloadsEntry {
        id: entry
        objectName: "patchmanNetNoWifiDownloads"
        visible: cover.downloads
        songs: cover.downloadsSongs
        mb: cover.downloadsMb
        onTapped: cover.openDownloads()
    }
    // Below the entry: 32 px gap, down to 8 px if the notice would not fit
    readonly property real noticeHeight: 92 + 24 + heading.height + 28 + message.height + 12 + status.height + 32 + 58
    readonly property real noticeTop: !downloads ? 64 : Math.max(entry.height + 8, Math.min(entry.height + 32, height - noticeHeight - 12))
    // Wi-Fi mark (made by native/gen-net-icons.py)
    Image {
        id: mark
        objectName: "patchmanNetNoWifiIcon"
        anchors { top: parent.top; topMargin: cover.noticeTop; horizontalCenter: parent.horizontalCenter }
        source: Qt.resolvedUrl("images/net_wifi_large.png")
    }
    SCmnLabel {
        id: heading
        anchors { top: parent.top; topMargin: cover.noticeTop + 92 + 24; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: "Wi-Fi"
        font { pixelSize: viewstyle.textsize.LL; weight: Font.Light }
        color: viewstyle.textcolor.L1
        horizontalAlignment: Text.AlignHCenter
    }
    SCmnLabel {
        id: message
        objectName: "patchmanNetNoWifiText"
        anchors { top: heading.bottom; topMargin: 28; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: Tn.t("This feature requires an Internet connection over Wi-Fi.") + viewstyle.empty_string
        font.pixelSize: viewstyle.textsize.S
        color: viewstyle.textcolor.L2
        wrapMode: Text.WordWrap
        lineHeightMode: Text.FixedHeight
        lineHeight: 36
        horizontalAlignment: Text.AlignHCenter
    }
    SCmnLabel {
        id: status
        objectName: "patchmanNetNoWifiState"
        anchors { top: message.bottom; topMargin: 12; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: state.summary
        font.pixelSize: viewstyle.textsize.S
        color: viewstyle.textcolor.L3
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
    }
    GeneralSimpleButton {
        objectName: "patchmanNetNoWifiButton"
        anchors { top: status.bottom; topMargin: 32; horizontalCenter: parent.horizontalCenter }
        height: 58
        minimum_width: 392
        maximum_width: 392
        text: Tn.t("Wi-Fi settings") + viewstyle.empty_string
        text_size: viewstyle.textsize.M
        text_weight: Font.Light
        onClicked: cover.openWifi()
    }
}
