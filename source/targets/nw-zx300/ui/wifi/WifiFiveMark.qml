import QtQuick 2.3

// NW-ZX300 port r40: a small "5" at the lower right of Sony's Wi-Fi strength icon while the link is
// on 5 GHz (wifid's "freq", WifiState.fiveGHz), in the top bar (topbar/WifiGlyph.qml) and on the
// connected network's row of the Wi-Fi page (WifiPanel.qml). A child of the icon's Image, in its
// coordinates: Sony's stat_sys_wifi_active_signal_level_1..4.png are 38x28, the fan's ink x 14-34,
// y 4-24 (the dot at the lower left, its bottom row 24; the arcs end at y 19 on the right). The
// digit stands on the dot's bottom with its right edge at the ink's; the arcs' ends under it are
// covered by `backing` (the bar's black), so the digit reads as a mark of the icon.
Item {
    id: mark
    objectName: "patchmanWifiFive"
    property string fontFamily: ""
    property color color: "#ffffff"
    property color backing: "#000000"
    readonly property int baseLine: 25          // (the digit's bottom row: 24)
    readonly property int inkRight: 35          // (the ink's last column: 34)
    width: 38
    height: 28
    Rectangle {
        x: digit.x
        y: mark.baseLine - Math.round(digit.font.pixelSize * 0.72) - 2
        width: mark.inkRight + 1 - x
        height: mark.baseLine + 1 - y
        color: mark.backing
    }
    Text {
        id: digit
        objectName: "patchmanWifiFiveText"
        text: "5"
        font.family: mark.fontFamily
        font.pixelSize: 13
        font.weight: Font.DemiBold
        color: mark.color
        x: mark.inkRight - paintedWidth + 1
        y: mark.baseLine - baselineOffset
    }
}
