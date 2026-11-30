import QtQuick 2.3
// Stand-in for Sony's checkbox setting row (same properties and signals).
Item {
    property string title
    property string description
    property bool descriptionVisible: description !== ""
    property bool checkboxHideWhenDisabled: false
    property bool checked: false
    signal clicked()
    signal edgeReleased()
    signal edgeCanceled()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    width: 480
    height: 84
}
