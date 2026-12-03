import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "../wifi"
import "NetText.js" as Tn

// NW-ZX300 port r40: the network player's pages (YouTube Music, DLNA) while Wi-Fi is off or not
// connected: the page under its title covered, as Sony's pages are for Source Direct (a Wi-Fi mark,
// the heading under it, the message under that, centred), with Wi-Fi's state and a button to Patchman's Wi-Fi page
// (openWifi; NetHome opens it over the page). Inside the page (as its child), so it moves and fades
// with it; Now Playing stays above it. Wi-Fi's state is read (ui/wifi/WifiState.qml) only while the
// page is shown; without Patchman's Wi-Fi (no wifid state) nothing is covered.
// r46 (owner: "when Internet is not available, add a entry that can access offline music above no
// internet notice"): on YouTube Music's page (`downloads`), Downloads above the notice
// (DownloadsEntry: the songs downloaded, which play without the network; openDownloads), the notice
// under it; `bottomInset` leaves the bar of what plays (MusicPanel's NowBar) uncovered.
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
    // under the page's title (Sony's ScreenTitleArea, found by its titleText)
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
    MouseArea { anchors.fill: parent }    // (the page's rows under it take nothing)
    DownloadsEntry {
        id: entry
        objectName: "patchmanNetNoWifiDownloads"
        visible: cover.downloads
        songs: cover.downloadsSongs
        mb: cover.downloadsMb
        onTapped: cover.openDownloads()
    }
    // (the notice under the entry: the mark 32 px under it, the rest as before; less, down to 8 px,
    // when the notice would not fit above the bar of what plays)
    readonly property real noticeHeight: 92 + 24 + heading.height + 28 + message.height + 12 + status.height + 32 + 58
    readonly property real noticeTop: !downloads ? 64 : Math.max(entry.height + 8, Math.min(entry.height + 32, height - noticeHeight - 12))
    // r40: a Wi-Fi mark above the heading (the DLNA tile's fan, 2.5 times as large:
    // native/gen-net-icons.py, images/net_wifi_large.png, 112 x 92)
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
