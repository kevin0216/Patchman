import QtQuick 2.3
// Stand-in for Sony's status-bar volume bar (qrc:/parts), r41 (tst_dsee_badge.qml).
Item {
    property int maxValue
    property int currentValue
    property bool visibleAvlsMark
    property int avlsVolumeMax
    property bool isAvlsOn
    height: 4
}
