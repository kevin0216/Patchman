import QtQuick 2.3
// Stand-in for Sony's navigation bar (qrc:/components/NavigationBar.qml, 0x5ef44c): its four
// buttons are Sony's StateButtons, each shown as properties[objectName]["Visible"] says; the right
// one is Sony's option menu.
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
