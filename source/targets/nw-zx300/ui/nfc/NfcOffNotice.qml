import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "NfcText.js" as Tn

// NW-ZX300 port r43 (owner's request): the card emulator's page while NFC is off (Sony's NFC switch,
// in Settings' Bluetooth category), as the network pages show NetHome's "Wi-Fi needed" panel
// (ui/net/NetNoWifi.qml): the page under its title covered, a mark (the Home tile's card, 2.5 times as
// large: native/gen-net-icons.py, images/nfc_large.png), the heading, the message and a button.
// Opened from Settings the button turns NFC on as Sony's own checkbox does: the Settings screen's
// nfcOnOffToggled() (found among the page's ancestors, with isNfcOn). Opened from Home there is no
// Settings screen to ask (Sony's player turns NFC on and off in its own C++ model, INfcService), so
// the panel says where the switch is instead. NfcPanel shows it while its NfcState says NFC is off.
Item {
    id: cover
    objectName: "patchmanNfcOff"
    property Item settings: null       // Sony's Settings screen, when the page was opened from there
    property bool asked: false         // the button was tapped; NFC is coming on
    function findSettings() {
        for (var p = cover.parent; p; p = p.parent)
            if (typeof p.nfcOnOffToggled === "function" && p.isNfcOn !== undefined) { settings = p; return }
        settings = null
    }
    Component.onCompleted: findSettings()
    onParentChanged: findSettings()
    onVisibleChanged: { if (visible) { asked = false; findSettings() } }
    function turnOn() {
        if (!settings || asked) return
        asked = true
        if (!settings.isNfcOn) settings.nfcOnOffToggled()
    }

    Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
    MouseArea { anchors.fill: parent }    // (the page's rows under it take nothing)
    Image {
        id: mark
        objectName: "patchmanNfcOffIcon"
        anchors { top: parent.top; topMargin: 64; horizontalCenter: parent.horizontalCenter }
        source: "images/nfc_large.png"
    }
    SCmnLabel {
        id: heading
        anchors { top: parent.top; topMargin: 64 + 92 + 24; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: "NFC"
        font { pixelSize: viewstyle.textsize.LL; weight: Font.Light }
        color: viewstyle.textcolor.L1
        horizontalAlignment: Text.AlignHCenter
    }
    SCmnLabel {
        id: message
        objectName: "patchmanNfcOffText"
        anchors { top: heading.bottom; topMargin: 28; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: Tn.t("The card emulator needs NFC.") + viewstyle.empty_string
        font.pixelSize: viewstyle.textsize.S
        color: viewstyle.textcolor.L2
        wrapMode: Text.WordWrap
        lineHeightMode: Text.FixedHeight
        lineHeight: 36
        horizontalAlignment: Text.AlignHCenter
    }
    SCmnLabel {
        id: status
        objectName: "patchmanNfcOffState"
        anchors { top: message.bottom; topMargin: 12; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
        text: (cover.asked ? Tn.t("Turning on NFC…")
               : cover.settings ? Tn.t("NFC is off")
               : Tn.t("Turn on NFC in Settings, under Bluetooth")) + viewstyle.empty_string
        font.pixelSize: viewstyle.textsize.S
        color: viewstyle.textcolor.L3
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
    }
    GeneralSimpleButton {
        objectName: "patchmanNfcOffButton"
        visible: !!cover.settings
        anchors { top: status.bottom; topMargin: 32; horizontalCenter: parent.horizontalCenter }
        height: 58
        minimum_width: 392
        maximum_width: 392
        text: Tn.t("Turn on NFC") + viewstyle.empty_string
        text_size: viewstyle.textsize.M
        text_weight: Font.Light
        onClicked: cover.turnOn()
    }
    // NFC takes a few seconds to come on; if it did not, the button works again
    Timer { interval: 8000; running: cover.asked; onTriggered: cover.asked = false }
}
