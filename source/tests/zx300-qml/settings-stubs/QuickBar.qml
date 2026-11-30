import QtQuick 2.3
// Stand-in for Sony's quick settings bar on top of Settings
Item {
    property bool brightnessIconVisible
    property bool isNcOn
    property bool isAsmOn
    property bool isNcAvailable
    property bool isAsmAvailable
    property bool isNcCapableHeadphoneModel
    property bool isAsmCapableHeadphoneModel
    property bool blueToothIconVisible
    property bool remoteControlIconVisible
    signal edgeReleased()
    signal edgeCanceled()
    signal pressedYPosition(int posY)
    signal movedYPosition(int posY)
    width: 480
    height: 120
}
