import QtQuick 2.3
import "qrc:/parts"
import "DseeText.js" as Text

// NW-ZX300 port r40: on Bluetooth, Sony's DSEE HX / DSEE Ultimate page (resource 0x678bb6, through
// DseePage.qml) and DC Phase Linearizer page (0x671aa1, its own Loader line) turn their switch off
// and say the feature is not available, as they do themselves for Source Direct and ClearAudio+
// (Sony's SrcDirectOrClearAudioDialog, 0x670eb3: the page's background under the header, a heading
// at 100 px, the message under it, faded in over 100 ms): "Bluetooth Active", the message centred
// (as Patchman centres Sony's own message there). Sony's sound service runs neither on
// Bluetooth (its own output tables; letting DSEE onto Bluetooth restarted the player, r40).
// Whether the output is Bluetooth: BtState.qml (Sony's status bar, 0x5fefd6).
Item {
    id: bt
    objectName: "patchmanBtUnavailable"
    property Item page: null
    property Item btState: BtState {}
    readonly property var statusBar: btState.statusBar
    readonly property bool bluetooth: btState.bluetooth
    // Sony's own message wins (Source Direct, ClearAudio+, a USB DAC connecting)
    readonly property bool shown: bluetooth && !!page && !page.usb_connect && !page.is_source_direct && !page.is_clear_audio_plus
    // The panel takes no touches, so Sony's swipes (to the next effect, down to the player) work
    // over it as on the page; the page's own controls under it are disabled instead: the switch
    // (Sony's condition and not Bluetooth) and the type pull-down (passed, or found on the page).
    function attach(page_, header, switchButton, pullDown) {
        page = page_
        parent = page_
        anchors.top = header.bottom
        anchors.left = page_.left
        width = 480
        height = 452
        z = 50
        switchButton.enabled = Qt.binding(function() {
            return !bt.bluetooth && ((!page_.usb_connect) ? !(page_.is_source_direct || page_.is_clear_audio_plus) : false)
        })
        if (!pullDown) {
            for (var i = 0; i < page_.children.length; i++) {
                var c = page_.children[i]
                if (c.dialogTitle !== undefined && c.listData !== undefined) { pullDown = c; break }
            }
        }
        if (pullDown) pullDown.enabled = Qt.binding(function() { return !bt.bluetooth })
        btState.parent = bt
        btState.find()
    }

    Rectangle {
        id: panel
        objectName: "patchmanBtUnavailablePanel"
        anchors.fill: parent
        color: viewstyle.bgcolor.D1
        opacity: bt.shown ? 1.0 : 0.0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 100 } }
        SCmnLabel {
            id: heading
            anchors { top: parent.top; topMargin: 100; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
            objectName: "patchmanBtUnavailableHeading"
            text: Text.t(Text.BT_ACTIVE) + viewstyle.empty_string
            font { pixelSize: viewstyle.textsize.LL; weight: Font.Light }
            color: viewstyle.textcolor.L1
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        SCmnLabel {
            objectName: "patchmanBtUnavailableText"
            height: 180
            anchors { top: heading.bottom; topMargin: 28; left: parent.left; leftMargin: 20; right: parent.right; rightMargin: 20 }
            text: Text.t(Text.BT_UNAVAILABLE) + viewstyle.empty_string
            font.pixelSize: viewstyle.textsize.S
            color: viewstyle.textcolor.L2
            wrapMode: Text.WordWrap
            lineHeightMode: Text.FixedHeight
            lineHeight: 36
            maximumLineCount: 5
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignTop
        }
    }
}
