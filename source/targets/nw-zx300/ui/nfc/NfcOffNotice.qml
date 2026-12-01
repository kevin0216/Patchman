import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "NfcText.js" as Tn

// Covers the card emulator page while NFC is off
Item {
    id: cover
    objectName: "patchmanNfcOff"
    property Item settings: null       // Sony's Settings screen, when opened from there
    property bool asked: false         // button tapped, NFC coming on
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
    MouseArea { anchors.fill: parent }    // rows under it take nothing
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
    // If NFC didn't come on in a few seconds, then the button works again
    Timer { interval: 8000; running: cover.asked; onTriggered: cover.asked = false }
}
