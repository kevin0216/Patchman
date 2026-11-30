import QtQuick 2.3
import "../wifi"

// NW-ZX300 port: the Wi-Fi strength in the top bar while Wi-Fi is connected. The icons are Sony's
// own status-bar images (stat_sys_wifi_active_signal_level_1..4.png), which the player carries but
// the ZX300 never shows; drawn at their own size, cropped to their ink (r16): the 38 px images
// leave 14 px empty on the left, which made the gap beside Bluetooth too wide.
Item {
    id: glyph
    objectName: "compactWifi"
    property string imagePath: "qrc:/assets/images/"
    property string wifiDir: "file:///tmp/patchman-wifi/ui/"
    readonly property int shownLevel: wifi.connected ? Math.max(1, Math.min(4, wifi.level)) : 0
    readonly property bool enabledIcon: shownLevel > 0 && icon.status === Image.Ready
    // the ink of levels 1-4 (measured in Sony's PNGs): x 14-34, so 21 px from x 14
    readonly property int inkX: 14
    readonly property int inkWidth: 21
    visible: enabledIcon
    width: enabledIcon ? inkWidth : 0
    height: 28
    clip: true

    // r41: read only while the header shows (RightCluster binds this to its own visible); not on this
    // item's visible, which follows the icon (it would never come back)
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
        // r40: on 5 GHz, a small "5" at the icon's lower right
        WifiFiveMark {
            visible: wifi.fiveGHz
            fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
        }
    }
}
