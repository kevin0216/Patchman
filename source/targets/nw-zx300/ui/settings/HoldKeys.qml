import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "../i18n/PatchmanText.js" as PmText
import "../common"

// Nextman r45 (owner's request): what HOLD blocks. Settings > Device Settings loads this file
// (resource 0x65ad72, one Loader line under Sony's own HOLD row, "Disable touch screen during HOLD")
// as the row "Buttons Locked by HOLD", which opens a page laid out as Sony's list screens:
//   All                        Sony's HOLD: the five side buttons and holding the power button
//   Volumes                    only the volume buttons
//   Play Controls              only play/pause, next and previous
//   Touch Screen Only          no button (owner, r45: volume and play controls work), holding the
//                              power button included: only the touch screen, by Sony's setting
//                              above the row (the page says so while that is off: turning it on
//                              goes through Sony's own question, so it is left to its row)
// (Only All locks holding the power button, which opens the power menu.)
// The choice is saved to /data/sony-peq/runtime/hold-keys.txt (its first line "all", "volumes",
// "play" or "touch"; missing, or the earlier "both": all) and read back. Patchman's hook in Sony's app (native/apphook.cpp, hold_lets) reads
// it when a key comes with HOLD on: Sony's HardkeyModel marks every side button pressed under HOLD
// (HardKey | 0x8000), and nothing downstream acts on a marked key; for the keys the choice lets
// through the hook clears the mark, so they work as with HOLD off. Sony's Back closes the page
// (Device Settings' closePeqPanel).
Item {
    id: hold
    objectName: "patchmanHoldKeys"
    width: 480
    height: row.height
    property string url: "file:///data/sony-peq/runtime/hold-keys.txt"
    property string selected: "all"
    property var reader: null
    property var page: null
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    readonly property var choices: ["all", "volumes", "play", "touch"]
    readonly property var labels: ["All", "Volumes", "Play Controls", "Touch Screen Only"]
    readonly property var notes: ["Every button (Sony's HOLD)", "Play controls still work",
                                  "Volume still works", "Every button still works"]

    function label(value) {
        var i = choices.indexOf(value)
        return PmText.t(labels[i < 0 ? 0 : i])
    }
    // Reads the file; `done` (if given) gets the choice. A read asked for while one is under way is
    // made once it ends (the answer then counts, as the file may have changed meanwhile).
    property var waiting: []
    property bool again: false
    function read(done) {
        if (done) waiting = waiting.concat([done])
        if (reader && reader.readyState !== XMLHttpRequest.DONE) { again = true; return }
        again = false
        var xhr = reader || new XMLHttpRequest()     // (one request object, reopened: Qt 5.3)
        reader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            // (the first line: Qt's file PUT may leave a longer old choice's end after it)
            var v = xhr.responseText.split("\n")[0].replace(/^\s+|\s+$/g, "")
            hold.selected = choices.indexOf(v) >= 0 ? v : "all"
            if (hold.again) { readAgain.start(); return }
            var w = hold.waiting
            hold.waiting = []
            for (var i = 0; i < w.length; i++) w[i](hold.selected)
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
    }
    Timer { id: readAgain; interval: 1; onTriggered: hold.read() }
    Component.onCompleted: read()
    onVisibleChanged: if (visible) read()

    // Sony's screen (the item Device Settings' patch gives closePeqPanel): the page goes over it,
    // and the row tells it about drags for Sony's edge glow, as Sony's own rows do
    function screen() {
        var p = hold.parent
        while (p && p.closePeqPanel === undefined) p = p.parent
        return p
    }
    function edge(name, y) {
        var s = screen()
        if (s && typeof s[name] === "function") s[name](y)
    }

    SettingItemNormal {
        id: row
        objectName: "patchmanHoldKeysRow"
        width: hold.width
        title: PmText.t("Buttons Locked by HOLD") + hold.pmLang
        description: hold.label(hold.selected) + hold.pmLang
        onClicked: hold.open()
        onEdgeReleased: hold.edge("onReleased")
        onEdgeCanceled: hold.edge("onReleased")
        onPressedYPosition: hold.edge("pressedYPosition", posY)
        onMovedYPosition: hold.edge("movingYPosition", posY)
    }

    function open() {
        if (page) return
        var s = screen()
        page = pageComponent.createObject(s || hold, { })
    }
    // Sony's Back: true when it closed the page
    function close() {
        if (!page) return false
        page.destroy()
        page = null
        read()
        return true
    }
    Component.onDestruction: if (page) page.destroy()

    Component {
        id: pageComponent
        Rectangle {
            id: panel
            objectName: "patchmanHoldKeysPage"
            anchors.fill: parent
            z: 1000
            color: typeof viewstyle !== "undefined" ? viewstyle.bgcolor.D1 : "black"
            property bool saving: false
            property string message: ""
            property var writer: null
            function select(value) {
                if (saving || hold.choices.indexOf(value) < 0 || value === hold.selected) return
                saving = true
                message = ""
                var xhr = new XMLHttpRequest()
                writer = xhr
                xhr.onreadystatechange = function () {
                    if (xhr.readyState !== XMLHttpRequest.DONE) return
                    hold.read(function (actual) {
                        if (!panel.saving) return
                        timeout.stop()
                        panel.saving = false
                        if (actual !== value) panel.message = "Could not save. Please try again."
                    })
                }
                timeout.start()
                xhr.open("PUT", hold.url)
                xhr.send(value + "\n")
            }
            Timer {
                id: timeout
                interval: 3000
                onTriggered: { panel.saving = false; panel.message = "Setting timed out. Please try again." }
            }
            MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

            ScreenTitleArea {
                id: titleArea
                objectName: "patchmanHoldKeysTitle"
                z: 11
                titleText: PmText.t("Buttons Locked by HOLD") + hold.pmLang
                visibleMusicLibraryTopicon: false
                fontWeight: Font.Light
            }
            Flickable {
                id: flick
                objectName: "patchmanHoldKeysList"
                anchors.top: titleArea.bottom
                anchors.bottom: parent.bottom
                width: 480
                contentHeight: column.height
                interactive: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                maximumFlickVelocity: 8000
                clip: true
                Column {
                    id: column
                    width: 480
                    Item {
                        width: 480
                        height: 30 + categoryText.height + categorySep.height
                        SCmnLabel {
                            id: categoryText
                            objectName: "patchmanHoldKeysCategory"
                            x: 20
                            y: 30
                            width: 440
                            text: PmText.t("While HOLD is on, lock") + hold.pmLang
                            color: viewstyle.textcolor.L2
                            font.pixelSize: viewstyle.textsize.S
                            font.weight: Font.Normal
                        }
                        Image { id: categorySep; anchors.top: categoryText.bottom; source: "qrc:/assets/images/separator_sub.png" }
                    }
                    Repeater {
                        model: hold.labels
                        delegate: ChoiceRow {
                            objectName: "holdChoice" + index
                            radio: true
                            chosen: hold.selected === hold.choices[index]
                            title: PmText.t(modelData) + hold.pmLang
                            value: PmText.t(hold.notes[index]) + hold.pmLang
                            enabled: !panel.saving
                            dimmed: false
                            onTapped: panel.select(hold.choices[index])
                        }
                    }
                    SCmnLabel {
                        objectName: "patchmanHoldKeysMessage"
                        x: 20
                        width: 440
                        height: implicitHeight + 40
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.WordWrap
                        // r45: Touch Screen Only while Sony's touch setting is off locks nothing
                        readonly property var sony: hold.screen()
                        readonly property bool touchOff: hold.selected === "touch" && !!sony
                                                         && sony.isDisableScreenTouchDuringHold === false
                        text: (panel.message.length ? PmText.t(panel.message)
                               : touchOff ? PmText.t("Touch Screen Only locks just the touch screen: also turn on the touch screen setting above, or HOLD locks nothing.")
                               : PmText.t("Except with All, holding the power button opens the power menu. The touch screen follows the setting above.")) + hold.pmLang
                        color: viewstyle.textcolor.L2
                        font.pixelSize: viewstyle.textsize.S
                        font.weight: Font.Light
                    }
                }
            }
            ListEdges { list: flick }
        }
    }
}
