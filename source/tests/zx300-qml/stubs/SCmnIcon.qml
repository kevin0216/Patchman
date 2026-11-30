import QtQuick 2.3
// Stand-in for Sony's icon button
Item {
    property string iconPath
    property string pressedIconPath
    signal clicked()
    signal edgeReleased()
    signal edgeCanceled()
}
