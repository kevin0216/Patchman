import QtQuick 2.3
import "qrc:/parts"
import "DseeText.js" as Text

// "Bluetooth Active" notice for Sony's DSEE and DC Phase pages
Item {
    id: bt
    objectName: "patchmanBtUnavailable"
    property Item page: null
    property Item btState: BtState {}
    readonly property var statusBar: btState.statusBar
    readonly property bool bluetooth: btState.bluetooth
    // Sony's own message wins (Source Direct, ClearAudio+, USB DAC connecting)
    readonly property bool shown: bluetooth && !!page && !page.usb_connect && !page.is_source_direct && !page.is_clear_audio_plus
    // Panel takes no touches, so Sony's swipes still work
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
