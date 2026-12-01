import QtQuick 2.3
import "qrc:/parts"
import "PowerText.js" as Tn

// Power menu (Restart / Power off) in place of Sony's "Power off?" dialog
Item {
    id: menu
    objectName: "patchmanPowerMenu"
    property var dialog: null          // Sony's dialog host (its dmpDialog)
    property string hookCmd: "file:///tmp/patchman-app/cmd"
    anchors.fill: parent
    z: 100
    // Dialog text in Sony's language (bound, may load before the translation)
    property string powerText: qsTranslate("QObject", "010096") + viewstyle.empty_string   // (tests set it)
    readonly property bool shown: !!dialog && dialog.state === "OkCancelDialog"
                                  && powerText !== "010096" && powerText.length > 0
                                  && (dialog.top_message === powerText || dialog.bottom_message === powerText)
    visible: shown
    property bool restarting: false
    onShownChanged: restarting = false

    // Hide Sony's own dialog box in the same frame (later lets it flash)
    property var sonyLoader: null
    onDialogChanged: bindSony()
    Component.onCompleted: bindSony()
    function bindSony() {
        if (!dialog || sonyLoader) return
        for (var i = 0; i < dialog.children.length; i++) {
            var c = dialog.children[i]
            if (c !== menu && c.item !== undefined && c.source !== undefined) { sonyLoader = c; break }
        }
        if (sonyLoader) sonyLoader.visible = Qt.binding(function () { return !menu.shown })
    }

    function powerOff() {
        if (dialog) dialog.accepted()
    }
    function restart() {
        if (restarting) return
        restarting = true
        var x = new XMLHttpRequest()
        x.open("PUT", hookCmd)
        x.send("reboot\n")
    }

    Item {
        id: box
        objectName: "patchmanPowerMenuBox"
        width: 361
        height: message.height + 90
        anchors.centerIn: parent
        MouseArea { anchors.fill: parent }   // (Sony's box under it takes nothing)
        BorderImage {
            anchors.fill: parent
            source: "qrc:/assets/images/popup_area_center_4r.png"
            border { left: 4; top: 4; right: 4; bottom: 4 }
            horizontalTileMode: BorderImage.Repeat
        }
        SCmnLabel {
            id: message
            objectName: "patchmanPowerMenuText"
            x: 20
            width: parent.width - 40
            height: Math.max(120, implicitHeight + 60)
            horizontalAlignment: Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
            wrapMode: Text.Wrap
            text: (menu.restarting ? Tn.t("Restarting…") : Tn.t("Power off or restart?")) + viewstyle.empty_string
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.L
            font.weight: Font.Light
        }
        // Restart (left), Power off (right, where Sony's OK is)
        Repeater {
            model: [
                { label: "Restart", action: "restart", x: 0, w: 181, image: "left" },
                { label: "Power off", action: "off", x: 181, w: 180, image: "right" }
            ]
            Item {
                x: modelData.x
                y: box.height - 90
                width: modelData.w
                height: 90
                Image {
                    anchors.fill: parent
                    source: "qrc:/assets/images/btn_popup_2button_" + modelData.image
                            + (area.pressed ? "_pressed.png" : "_normal.png")
                }
                SCmnLabel {
                    anchors.fill: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: Tn.t(modelData.label) + viewstyle.empty_string
                    color: viewstyle.textcolor.L1
                    opacity: menu.restarting ? 0.4 : 1
                    font.pixelSize: viewstyle.textsize.L
                    font.weight: Font.Light
                }
                MouseArea {
                    id: area
                    objectName: "patchmanPowerMenu_" + modelData.action
                    anchors.fill: parent
                    enabled: !menu.restarting
                    onClicked: modelData.action === "restart" ? menu.restart() : menu.powerOff()
                }
            }
        }
    }
}
