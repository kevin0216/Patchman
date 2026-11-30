import QtQuick 2.3
// Stand-in for Sony's SCmnButton (qrc:/parts): its components and signals; a tap presses, then clicks.
Item {
    property Component loadComponent
    property Component pressedComponent
    property Component disableComponent
    property bool enable: true
    property bool isEnablePressAndHold: false
    signal clicked()
    signal pressed()
    signal released()
    signal edgeReleased()
    signal pressAndHold()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    signal edgeCanceled()
    MouseArea {
        anchors.fill: parent
        onPressed: parent.pressed()
        onClicked: if (parent.enable) parent.clicked()
    }
}
