import QtQuick 2.3
// Stand-in for Sony's icon button (qrc:/parts/SCmnIcon.qml): its icon paths and signals.
Item {
    property string iconPath
    property string pressedIconPath
    signal clicked()
    signal edgeReleased()
    signal edgeCanceled()
}
