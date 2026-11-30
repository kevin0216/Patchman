import QtQuick 2.3

// Stand-in for Sony's ImePanelPopup.qml
Rectangle {
    property string initInputContent
    property string inputTitle
    property int inputMaxLength: 255
    property int inputPanelImh: Qt.ImhNone          // as Sony's (a field's input hints)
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
            // Cursor starts at the front, so a test sees a page move it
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
