import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "NetText.js" as Tn
import "../common"
import "../common/ListEdges.js" as Edges

// NW-ZX300 port r16: the DLNA receiver. While it is on and Wi-Fi is connected, the Walkman shows
// up in DLNA/UPnP apps (BubbleUPnP, Hi-Fi Cast, Windows "Cast to device", …) as a renderer, and
// what they send plays here: FLAC, ALAC, WAV, MP3, AAC, Ogg Vorbis. Laid out as Sony's settings
// pages: the switch as Sony's setting row, the name and state under it, then what plays.
Rectangle {
    id: panel
    objectName: "patchmanNetReceiver"
    property var net: null
    signal closed()
    signal soundSettings()   // r39: Options ▸ Sound settings on Now Playing (NetHome opens them)
    signal soundDrag(real lift)                  // r39: Now Playing dragged up (NetHome: Sony's slide)
    property var dialogs: null                   // r39: Sony's dialog manager (Now Playing's options)
    signal systemSettings()                      // r39: Options ▸ Settings
    signal soundDragEnd(real lift, real speed)
    signal openWifi()                            // r40: the Wi-Fi page (NetHome opens it)
    function showPlayerOptions() { if (showNow) nowPlaying.showPlayerOptions() }
    // r39: the player options are open on Now Playing (NetHome gets Sony's player screen ready under
    // the page, so Sound settings slides in at once)
    readonly property bool soundMenuOpen: showNow && nowPlaying.soundMenuOpen
    // r39: Now Playing in front at once, without its own slide (Sony's swipe up from Home moves it)
    function showNowAtOnce() { nowPlaying.animate = false; showNow = true; settleNow.restart() }
    property bool showNow: false
    // r41: Now Playing alone over Sony's screen, as on the YouTube Music page (MusicPanel.qml)
    property bool nowAlone: false
    function nowBelow() { settleNow.stop(); nowPlaying.animate = false; showNow = false; nowAlone = true }
    function nowUp() { nowPlaying.animate = true; showNow = true; if (nowPlaying.y <= 0) nowAlone = false }
    color: nowAlone ? "transparent" : viewstyle.bgcolor.D1
    // r39: nothing of the page over Sony's navigation bar under it (Now Playing slides up from the
    // page's bottom edge and is pulled down past it), as Sony's grid clips its own screens
    clip: true
    MouseArea { anchors.fill: parent }

    function shown() { }
    function back() {
        if (showNow) { if (nowPlaying.back()) showNow = false; return false }
        return true
    }

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanNetReceiverTitle"
        z: 11
        titleText: Tn.t("DLNA") + viewstyle.empty_string
        visibleMusicLibraryTopicon: true
        fontWeight: Font.Light
        onMusicLibraryTopiconClicked: panel.closed()
        visible: !panel.nowAlone        // r41
    }

    Flickable {
        id: flick
        visible: !panel.nowAlone        // r41
        anchors.top: titleArea.bottom
        anchors.bottom: nowBar.visible ? nowBar.top : parent.bottom
        width: 480
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        Column {
            id: column
            width: 480
            SettingItemCheckbox {
                id: dlnaSwitch
                onPressedYPosition: Edges.press(dlnaSwitch, posY)
                onMovedYPosition: Edges.move(dlnaSwitch, posY)
                onEdgeReleased: Edges.release(dlnaSwitch)
                onEdgeCanceled: Edges.release(dlnaSwitch)
                objectName: "patchmanNetDlnaSwitch"
                title: Tn.t("DLNA receiver") + viewstyle.empty_string
                description: (!panel.net ? "" : !panel.net.dlnaOn ? Tn.t("Off")
                    : panel.net.online ? Tn.t("Visible as “%1”", panel.net.dlnaName)
                    : Tn.t("Waiting for Wi-Fi")) + viewstyle.empty_string
                checked: !!panel.net && panel.net.dlnaOn
                enabled: !!panel.net && panel.net.installed
                onClicked: panel.net.setDlna(!panel.net.dlnaOn)
            }
            SCmnLabel {
                x: 20
                width: 440
                height: implicitHeight + 40
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (!panel.net || !panel.net.installed ? Tn.t("The network player is not running.")
                    : !panel.net.dlnaOn ? Tn.t("Turn the receiver on to play from a phone or computer over Wi-Fi.")
                    : !panel.net.online ? Tn.t("Connect to Wi-Fi in Settings ▸ Wi-Fi.")
                    : Tn.t("In a DLNA or UPnP app on your phone or computer, choose “%1” as the player. FLAC, ALAC, WAV, MP3, AAC and Ogg Vorbis play; above 48 kHz is converted to 44.1 or 48 kHz.", panel.net.dlnaName)) + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            NetRow {
                header: true
                title: Tn.t("Now playing") + viewstyle.empty_string
                visible: !!panel.net && panel.net.active && panel.net.src === "url"
            }
            NetRow {
                visible: !!panel.net && panel.net.active && panel.net.src === "url"
                title: panel.net ? panel.net.title || "—" : ""
                subtitle: panel.net ? [panel.net.artist, panel.net.album].filter(function (s) { return s.length > 0 }).join(" — ") : ""
                art: panel.net ? panel.net.art : ""
                onTapped: panel.showNow = true
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: flick }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.visible && flick.height < flick.contentHeight
    }
    NowBar {
        id: nowBar
        anchors.bottom: parent.bottom
        net: panel.net
        visible: !!panel.net && panel.net.active && !panel.showNow
        onTapped: panel.showNow = true
    }
    NowPlaying {
        id: nowPlaying
        width: parent.width
        height: parent.height
        z: 20
        net: panel.net
        onDismissed: panel.showNow = false
        onSoundSettings: panel.soundSettings()
        onSoundDrag: panel.soundDrag(lift)
        dialogs: panel.dialogs
        onSystemSettings: panel.systemSettings()
        onSoundDragEnd: panel.soundDragEnd(lift, speed)
        // (r41: going down, the page's parts are under it again)
        Connections { target: panel; onShowNowChanged: if (panel.showNow) nowPlaying.pull = 0; else panel.nowAlone = false }
        // slides up from the bottom (r25, as on the YouTube Music page)
        y: panel.showNow ? 0 : height
        visible: y < height
        onYChanged: if (y <= 0 && panel.nowAlone) panel.nowAlone = false    // r41: up: the page under it
        // r39: placed at once when it gets its size (the page is made at height 0, then sized: the slide
        // showed it shrinking away as the page opened); it slides only after that
        property bool animate: false
        onHeightChanged: if (height > 0 && !animate) settleNow.start()
        Timer { id: settleNow; interval: 1; onTriggered: nowPlaying.animate = true }
        Behavior on y { enabled: nowPlaying.animate; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
    }
    // r40: Wi-Fi off or not connected: the page says so, with a button to the Wi-Fi page
    NetNoWifi { visible: shown && !panel.nowAlone; onOpenWifi: panel.openWifi() }   // (r41: not under Now Playing alone)
}
