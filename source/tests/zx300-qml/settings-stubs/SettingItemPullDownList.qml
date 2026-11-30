import QtQuick 2.3
// Stand-in for Sony's pull-down setting row (same properties and signals).
Item {
    property string dialogTitle
    property var listData
    property string currentText
    signal selected(int item_id)
    signal edgeReleased()
    signal edgeCanceled()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    width: 480
    height: 84
}
