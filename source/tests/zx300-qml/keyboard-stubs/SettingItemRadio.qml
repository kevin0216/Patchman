import QtQuick 2.3
import QtQuick.Controls 1.2
// Stand-in for Sony's radio setting row (same properties and signals).
Item {
    property string title
    property string description
    property bool checked: false
    property ExclusiveGroup exclusiveGroup
    signal clicked()
    signal edgeReleased()
    signal edgeCanceled()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    width: 480
    height: 85
}
