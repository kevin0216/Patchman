import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "../i18n/PatchmanText.js" as PmText
import "../common"

// Device Settings row "Buttons Locked by HOLD" and its page
Item {
    id: hold
    objectName: "patchmanHoldKeys"
    width: 480
    height: row.height
    property string url: "file:///data/sony-peq/runtime/hold-keys.txt"
    property string selected: "all"
    property var reader: null
    property var page: null
    readonly property var choices: ["all", "volumes", "play", "touch"]
    readonly property var labels: ["All", "Volumes", "Play Controls", "Touch Screen Only"]
    readonly property var notes: ["Every button (Sony's HOLD)", "Play controls still work",
                                  "Volume still works", "Every button still works"]

    function label(value) {
        var i = choices.indexOf(value)
        return PmText.t(labels[i < 0 ? 0 : i])
    }
    // Read the file, done (if given) gets the choice
    property var waiting: []
    property bool again: false
    function read(done) {
        if (done) waiting = waiting.concat([done])
        if (noAnswer.running) { again = true; return }
        again = false
        noAnswer.start()
        var xhr = reader || new XMLHttpRequest()     // Qt 5.3: reuse one request
        reader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            noAnswer.stop()
            // first line only (Qt's file PUT may leave an older longer value's end)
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
    // No file yet (nothing chosen) may never answer
    Timer { id: noAnswer; interval: 800; onTriggered: if (hold.again) hold.read() }
    Component.onCompleted: read()
    onVisibleChanged: if (visible) read()

    // Sony's screen (given to closePeqPanel)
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
        title: PmText.t("Buttons Locked by HOLD") + viewstyle.empty_string
        description: hold.label(hold.selected) + viewstyle.empty_string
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
            MouseArea { anchors.fill: parent }   // block taps to Settings underneath

            ScreenTitleArea {
                id: titleArea
                objectName: "patchmanHoldKeysTitle"
                z: 11
                titleText: PmText.t("Buttons Locked by HOLD") + viewstyle.empty_string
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
                            text: PmText.t("While HOLD is on, lock") + viewstyle.empty_string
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
                            title: PmText.t(modelData) + viewstyle.empty_string
                            value: PmText.t(hold.notes[index]) + viewstyle.empty_string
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
                        // Touch Screen Only with Sony's touch setting off locks nothing
                        readonly property var sony: hold.screen()
                        readonly property bool touchOff: hold.selected === "touch" && !!sony
                                                         && sony.isDisableScreenTouchDuringHold === false
                        text: (panel.message.length ? PmText.t(panel.message)
                               : touchOff ? PmText.t("Touch Screen Only locks just the touch screen: also turn on the touch screen setting above, or HOLD locks nothing.")
                               : PmText.t("Except with All, holding the power button opens the power menu. The touch screen follows the setting above.")) + viewstyle.empty_string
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
