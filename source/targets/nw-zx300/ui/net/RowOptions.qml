import QtQuick 2.3
import "qrc:/parts"

// NW-ZX300 port r24: a row's options (press and hold a row in YouTube Music), in the manner of
// Sony's option menu: the page dimmed, a list of choices in Sony's list style over it. `options`
// is [{label, action}]; tapping one emits chosen(action); tapping outside or Back closes it.
Item {
    id: menu
    objectName: "patchmanNetRowOptions"
    property string title: ""
    property var options: []
    property bool open: false
    signal chosen(string action)
    visible: open || fade.running
    opacity: open ? 1 : 0
    Behavior on opacity { NumberAnimation { id: fade; duration: 150; easing.type: Easing.OutQuad } }

    function show(t, opts) { title = t; options = opts; open = true }
    function close() { open = false }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.6
    }
    MouseArea { anchors.fill: parent; onClicked: menu.close() }
    Rectangle {
        id: box
        width: 440
        height: head.height + list.height
        anchors.centerIn: parent
        color: "#1a1a1a"
        border.color: "#333333"
        scale: menu.open ? 1 : 0.94
        Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutQuad } }
        MouseArea { anchors.fill: parent }   // taps on the box do not close it
        SCmnLabel {
            id: head
            x: 20
            width: 400
            height: 64
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: menu.title
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Normal
        }
        Column {
            id: list
            anchors.top: head.bottom
            width: parent.width
            Repeater {
                model: menu.options
                Item {
                    width: 440
                    height: 72
                    Rectangle { width: parent.width; height: 1; color: "#333333" }
                    Image { anchors.fill: parent; visible: area.pressed; source: "qrc:/list_full_pressed.png" }
                    // Sony's option-menu icon for the choice, as Sony's own option menu shows them
                    Image {
                        id: optIcon
                        x: 20
                        anchors.verticalCenter: parent.verticalCenter
                        source: modelData.icon || ""
                        visible: status === Image.Ready
                    }
                    SCmnLabel {
                        x: optIcon.visible ? optIcon.x + optIcon.width + 16 : 20
                        width: 420 - x
                        height: parent.height
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: modelData.label
                        color: viewstyle.textcolor.L1
                        font.pixelSize: viewstyle.textsize.M
                        font.weight: Font.Light
                    }
                    MouseArea {
                        id: area
                        objectName: "patchmanNetOption_" + modelData.action
                        anchors.fill: parent
                        onClicked: { menu.close(); menu.chosen(modelData.action) }
                    }
                }
            }
        }
    }
}
