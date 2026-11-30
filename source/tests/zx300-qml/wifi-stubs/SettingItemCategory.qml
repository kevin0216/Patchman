import QtQuick 2.3
// Stand-in for Sony's setting category (a Column: title, then the rows).
Column {
    property string title
    signal edgeReleased()
    signal edgeCanceled()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    width: 480
    Text { text: parent.title; height: 84 }
}
