import QtQuick 2.3
// Stand-in for Sony's NavigationBar.qml (0x5ef44c)
Rectangle {
    objectName: "stubNavigationBar"
    property var properties
    property bool optionMenuOpened: false
    color: "black"
    width: parent ? parent.width : 480
    height: 72
    MouseArea { anchors.fill: parent }
    Repeater {
        model: ["BackButton", "NowPlayingButton", "FunctionTopButton", "OptionButton"]
        Item {
            objectName: modelData
            x: index * 120
            width: 120
            height: 72
            visible: !!(properties && properties[modelData] && properties[modelData]["Visible"])
        }
    }
}
