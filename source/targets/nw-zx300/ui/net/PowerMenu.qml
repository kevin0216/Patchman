import QtQuick 2.3
import "qrc:/parts"
import "NetText.js" as Tn

// NW-ZX300 port r39: a power menu. Holding the power button opens Sony's "Power off? …" dialog
// (Sony's DialogManager, message 0124: an OkCancelDialog with Sony's text 010096, Cancel and OK).
// While it is open this menu stands in its place, drawn as Sony's OK/Cancel dialog is
// (qml-dump 0x60d024: popup_area_center_4r.png, btn_popup_2button_left/right): Restart and Power
// off, each done at once. Power off is Sony's own OK (the dialog host's accepted(), which Sony's
// DialogManager takes as OK); Restart asks Sony's power manager through Patchman's hook in Sony's
// app (its "reboot" command). Sony's Back closes it, as it closes Sony's dialog.
// r42 (owner: system wide): Sony's main window (0x611889) loads it over its dialog layer
// (qrc:/framework/Dialog.qml, its `dialog`) once at start, so it works on every screen and in every mode
// (USB DAC, Bluetooth receiver); NetHome made it before, only once Home had been laid out.
// r45 (owner: Restart only takes a while): while Sony's power manager restarts the Walkman, Sony's
// power-off screen says "Restarting" (restartScreen).
Item {
    id: menu
    objectName: "patchmanPowerMenu"
    property var dialog: null          // Sony's dialog host (its dmpDialog)
    property string hookCmd: "file:///tmp/patchman-app/cmd"
    anchors.fill: parent
    z: 100
    // the dialog's text in Sony's language, as Sony's app gives it (QObject::tr("010096"))
    // (r42: made at start, perhaps before Sony's translation is loaded, so it follows the language)
    property string powerText: qsTranslate("QObject", "010096") + viewstyle.empty_string   // (tests set it)
    // r45 (owner's request): the card emulator's splash when another reader reads the card
    // (ui/nfc/NfcSplash.qml), over every screen as this menu is: drawn in Sony's main window beside
    // the menu, under it
    Loader {
        id: nfcSplash
        objectName: "patchmanNfcSplashLoader"
        parent: menu.parent
        anchors.fill: parent
        z: 90
        source: "../nfc/NfcSplash.qml"
    }
    // r50: Look up lyrics (ui/lyrics/LyricsLookup.qml), over every screen as the splash is: the
    // options of Sony's player call lookUpLyrics() (the main window names this menu's Loader pmPower)
    Loader {
        id: lyricsLookup
        objectName: "patchmanLyricsLookupLoader"
        parent: menu.parent
        anchors.fill: parent
        z: 95
        source: "../lyrics/LyricsLookup.qml"
    }
    function lookUpLyrics() { if (lyricsLookup.item) lyricsLookup.item.lookUp() }
    // (for the lyrics mark of Sony's player screens: ui/lyrics/LyricsMark.qml)
    readonly property int lyricsSaved: lyricsLookup.item ? lyricsLookup.item.saved : 0
    readonly property bool shown: !!dialog && dialog.state === "OkCancelDialog"
                                  && powerText !== "010096" && powerText.length > 0
                                  && (dialog.top_message === powerText || dialog.bottom_message === powerText)
    visible: shown
    property bool restarting: false
    onShownChanged: restarting = false

    // Sony's own box (the dialog host's Loader, which loads each dialog) is not drawn while the menu
    // stands in it: its visibility is bound once, so it is hidden in the same moment the dialog
    // opens. (Hidden afterwards, Sony's box showed for a moment first, 2026-11-30: the host's state
    // is told before the Loader has made the new box.)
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
        rebootSoon.start()                  // (once the screen is drawn)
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
    // the Walkman still running after 2 minutes: the restart did not happen (no hook): back
    Timer {
        id: notRestarted
        interval: 120000
        onTriggered: { restartScreen.visible = false; menu.restarting = false }
    }

    // r45 (owner's request: "it takes time to restart"): Sony's power manager stops its services
    // before the restart, and nothing showed meanwhile. Sony's power-off screen (qml-dump 0x605e94,
    // ShutdownLogo.qml: black, qrc:/sys_shutdown_logo.png centred: the WALKMAN logo over
    // "Power Off" in #999999) with "Restarting" in place of "Power Off" (English only, the owner's
    // choice). The picture is Sony's own, from the app; its "Power Off" (x 156-327, y 527-556, cap
    // height 28 px, baseline 556) is covered. Over the whole window (its top item), taking every touch.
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
