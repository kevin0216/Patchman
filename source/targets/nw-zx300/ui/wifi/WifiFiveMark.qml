import QtQuick 2.3

// Small "5" on Sony's Wi-Fi icon on 5 GHz
Item {
    id: mark
    objectName: "patchmanWifiFive"
    property string fontFamily: ""
    property color color: "#ffffff"
    property color backing: "#000000"
    readonly property int baseLine: 25          // digit's bottom row: 24
    readonly property int inkRight: 35          // ink's last column: 34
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
