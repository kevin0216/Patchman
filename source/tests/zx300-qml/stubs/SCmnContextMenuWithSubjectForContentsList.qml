import QtQuick 2.3
// Stand-in for Sony's list row: loads its content and forwards a tap.
MouseArea {
    property bool need_edge_detect
    property Component loadComponent
    signal edgeReleased
    signal edgeCanceled
    signal pressedYPosition(real posY)
    signal movedYPosition(real posY)
    signal contextClicked
    // Sony's component fades a row in once its data is loaded.
    function changeState(flicking, slow) { visible = true; opacity = 1 }
    Loader { anchors.fill: parent; sourceComponent: parent.loadComponent }
}
