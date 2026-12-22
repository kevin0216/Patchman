import QtQuick 2.3
import "qrc:/parts"
import "NetText.js" as Tn

// Power menu (Restart / Power off) in place of Sony's dialog
Item {
    id: menu
    objectName: "patchmanPowerMenu"
    property var dialog: null          // Sony's dialog host (dmpDialog)
    property string hookCmd: "file:///tmp/patchman-app/cmd"
    anchors.fill: parent
    z: 100
    // dialog text in Sony's language, bound as it may load later
    property string powerText: qsTranslate("QObject", "010096") + viewstyle.empty_string   // tests set it
    // Card emulator splash when a reader reads the card
    Loader {
        id: nfcSplash
        objectName: "patchmanNfcSplashLoader"
        parent: menu.parent
        anchors.fill: parent
        z: 90
        source: "../nfc/NfcSplash.qml"
    }
    // Look up lyrics (ui/lyrics/LyricsLookup.qml)
    Loader {
        id: lyricsLookup
        objectName: "patchmanLyricsLookupLoader"
        parent: menu.parent
        anchors.fill: parent
        z: 95
        source: "../lyrics/LyricsLookup.qml"
    }
    function lookUpLyrics() { if (lyricsLookup.item) lyricsLookup.item.lookUp() }
    // for the lyrics mark of Sony's player screens
    readonly property int lyricsSaved: lyricsLookup.item ? lyricsLookup.item.saved : 0
    readonly property bool shown: !!dialog && dialog.state === "OkCancelDialog"
                                  && powerText !== "010096" && powerText.length > 0
                                  && (dialog.top_message === powerText || dialog.bottom_message === powerText)
    visible: shown
    // Screen on (pmPower.item.lit), so nothing is read for a dark screen
    property bool lit: true
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property var litReader: null
    function readLit() {
        var x = litReader || new XMLHttpRequest()      // Qt 5.3 keeps every failed request, so reuse one
        litReader = x
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.DONE) menu.lit = !/^\s*0\s*$/.test(x.responseText)
        }
        x.open("GET", brightnessUrl + "?r=" + Date.now())
        x.send()
    }
    Timer {
        objectName: "patchmanScreenPoll"
        interval: menu.lit ? 3000 : 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: menu.readLit()
    }
    property bool restarting: false
    onShownChanged: restarting = false

    // Hide Sony's dialog box under the menu (bound once, no flash)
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
        restartScreen.parent = topItem()
        restartScreen.visible = true
        rebootSoon.start()                  // once the screen is drawn
    }
    function topItem() {
        var p = menu
        while (p.parent) p = p.parent
        return p
    }
    Timer {
        id: rebootSoon
        interval: 150
        onTriggered: {
            var x = new XMLHttpRequest()
            x.open("PUT", menu.hookCmd)
            x.send("reboot\n")
            notRestarted.start()
        }
    }
    // If still running after 2 minutes, then the restart failed
    Timer {
        id: notRestarted
        interval: 120000
        onTriggered: { restartScreen.visible = false; menu.restarting = false }
    }

    // Restarting screen (like Sony's ShutdownLogo.qml), takes every touch
    Rectangle {
        id: restartScreen
        objectName: "patchmanRestartScreen"
        visible: false
        z: 100000
        width: parent ? parent.width : 480
        height: parent ? parent.height : 800
        color: "black"
        Item {
            width: 480
            height: 800
            anchors.centerIn: parent
            Image {
                objectName: "patchmanRestartLogo"
                anchors.centerIn: parent
                fillMode: Image.Pad
                source: restartScreen.visible ? "qrc:/sys_shutdown_logo.png" : ""
            }
            Rectangle { x: 0; y: 512; width: 480; height: 60; color: "black" }
            SCmnLabel {
                id: restartText
                objectName: "patchmanRestartText"
                width: 480
                y: 556 - baselineOffset
                horizontalAlignment: Text.AlignHCenter
                text: "Restarting"
                color: "#999999"
                font.pixelSize: 38
                font.weight: Font.Light
            }
        }
        MouseArea { anchors.fill: parent; preventStealing: true }
    }

    Item {
        id: box
        objectName: "patchmanPowerMenuBox"
        width: 361
        height: message.height + 90
        anchors.centerIn: parent
        MouseArea { anchors.fill: parent }   // Sony's box under it takes nothing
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
