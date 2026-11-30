import QtQuick 2.3
import "../wifi"

// Wi-Fi strength in the top bar while connected
Item {
    id: glyph
    objectName: "compactWifi"
    property string imagePath: "qrc:/assets/images/"
    property string wifiDir: "file:///tmp/patchman-wifi/ui/"
    readonly property int shownLevel: wifi.connected ? Math.max(1, Math.min(4, wifi.level)) : 0
    readonly property bool enabledIcon: shownLevel > 0 && icon.status === Image.Ready
    // ink of levels 1-4 (Sony's PNGs): x 14-34, 21 px from x 14
    readonly property int inkX: 14
    readonly property int inkWidth: 21
    visible: enabledIcon
    width: enabledIcon ? inkWidth : 0
    height: 28
    clip: true

    // Read only while the header shows (not this item's visible)
    property bool pollActive: true
    WifiState { id: wifi; active: glyph.pollActive; interval: 5000; stateUrl: glyph.wifiDir + "wifi.json"; commandUrl: glyph.wifiDir + "cmd" }
    Image {
        id: icon
        objectName: "compactWifiImage"
        x: -glyph.inkX
        anchors.verticalCenter: parent.verticalCenter
        source: glyph.shownLevel > 0 ? glyph.imagePath + "stat_sys_wifi_active_signal_level_" + glyph.shownLevel + ".png" : ""
        width: sourceSize.width
        height: sourceSize.height
        smooth: true
        // on 5 GHz, a small "5" at the icon's lower right
        WifiFiveMark {
            visible: wifi.fiveGHz
            fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
        }
    }
}
