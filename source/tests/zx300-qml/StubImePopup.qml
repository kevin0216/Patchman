import QtQuick 2.3

// Stand-in for Sony's qrc:/components/ImePanelPopup.qml: same properties and
// signals, and a navigation bar child with a "properties" property.
// r41: and Sony's input field (a TextInput bound to initInputContent, in a box).
Rectangle {
    property string initInputContent
    property string inputTitle
    property int inputMaxLength: 255
    property int inputPanelImh: Qt.ImhNone          // r42: as Sony's (a field's input hints)
    property string imeType
    property bool hasVolumeBar
    property var navigation
    signal cancelButtonClicked()
    signal okButtonClicked(string input_str)
    anchors.fill: parent
    color: "transparent"
    Rectangle {
        y: 116
        width: parent.width
        height: 105
        color: "#dcdcdc"
        TextInput {
            objectName: "stubImeInput"
            anchors.fill: parent
            text: initInputContent
            // (the cursor starts at the front here, so a test sees a page put it at the end)
            Component.onCompleted: cursorPosition = 0
        }
    }
    Item {
        objectName: "stubNavigationBar"
        property var properties: navigation
        anchors.bottom: parent.bottom
        width: parent.width
        height: 72
    }
}
