import QtQuick 2.3

// Stand-in for Sony's qrc:/components/ImePanelPopup.qml: same properties and
// signals, and a navigation bar child with a "properties" property.
Rectangle {
    property string initInputContent
    property string inputTitle
    property int inputMaxLength: 255
    property string imeType
    property bool hasVolumeBar
    property var navigation
    signal cancelButtonClicked()
    signal okButtonClicked(string input_str)
    anchors.fill: parent
    color: "transparent"
    Item {
        objectName: "stubNavigationBar"
        property var properties: navigation
        anchors.bottom: parent.bottom
        width: parent.width
        height: 72
    }
}
