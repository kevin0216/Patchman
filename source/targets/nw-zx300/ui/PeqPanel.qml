import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "i18n/PatchmanText.js" as PmText
import "common"
import "common/ListEdges.js" as Edges

// Nextman r45 (owner's request): Settings > Parametric EQ laid out as Sony's own list screens, from
// Sony's parts (ScreenTitleArea, Sony's setting row with its switch, the category label with Sony's sub
// separator, radio rows), with Sony's edge glow. It replaces v1.5.1's page of boxes and its own Back
// button: Sony's Back key closes it (Settings' closePeqPanel, v1.5.1's). What it does is v1.5.1's,
// unchanged: one request at a time to the PEQ backend (ui-command), its answer read from
// ui-state.json; the switch turns PEQ off, or on with the profile chosen last; a profile tapped is
// loaded and turned on. Installed where v1.5.1's is ($ROOT/ui/PeqPanel.qml), so its imports are
// relative to ui/.
Rectangle {
    id: panel
    objectName: "patchmanPeqPanel"
    color: typeof viewstyle !== "undefined" ? viewstyle.bgcolor.D1 : "black"
    signal closed()
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    property string runtimeUrl: "file:///data/sony-peq/runtime/"
    property bool busy: false
    property bool eqEnabled: false
    property bool backendReady: false
    property string selected: ""
    property string message: ""
    property string pendingId: ""
    property int serial: 0
    property int attempts: 0
    property bool reading: false
    property var profiles: []
    property var requestObject: null
    readonly property int leftMargin: 20

    function finishError(text) {
        poll.stop()
        busy = false
        message = text
    }
    function readFile(name, done) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE && panel.busy) done(xhr.responseText)
        }
        xhr.open("GET", runtimeUrl + name + "?r=" + Date.now())
        xhr.send()
    }
    function request(command, name) {
        if (busy) return
        pendingId = "p" + Date.now() + "-" + (++serial)
        var body = pendingId + "\n" + command + "\n"
        if (command === "load") body += name + "\n"
        busy = true
        message = "Applying..."
        attempts = 0
        reading = false
        var xhr = new XMLHttpRequest()
        requestObject = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || !panel.busy) return
            panel.readFile("ui-command", function(actual) {
                if (!panel.busy) return
                if (actual !== body) panel.finishError("Cannot write PEQ request. Refresh and try again.")
                else panel.checkState()
            })
        }
        poll.start()
        xhr.open("PUT", runtimeUrl + "ui-command")
        xhr.send(body)
    }
    function checkState() {
        if (reading || !busy) return
        reading = true
        readFile("ui-state.json", function(text) {
            panel.reading = false
            if (!panel.busy) return
            try {
                var state = JSON.parse(text)
                if (state.requestId !== panel.pendingId) return
                panel.eqEnabled = state.enabled
                panel.backendReady = state.backendReady
                panel.selected = state.selected
                panel.profiles = state.profiles
                panel.pollStop()
                panel.message = !state.ok ? state.error : (!state.backendReady ? "PEQ backend unavailable. Check the PEQ log." : "")
            } catch (error) { }
        })
    }
    function pollStop() { poll.stop(); busy = false }
    function toggle() {
        if (eqEnabled) request("off", "")
        else if (selected.length) request("load", selected)
        else message = "Choose a .txt profile below."
    }
    Component.onCompleted: request("refresh", "")
    Component.onDestruction: { busy = false; poll.stop(); if (requestObject) requestObject.abort() }
    Timer {
        id: poll
        interval: 100
        repeat: true
        onTriggered: {
            panel.attempts++
            if (panel.attempts >= 50) panel.finishError("No response. Refresh to check the current setting.")
            else panel.checkState()
        }
    }

    MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanPeqTitle"
        z: 11
        titleText: PmText.t("Parametric EQ") + panel.pmLang
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
    }

    Flickable {
        id: flick
        objectName: "patchmanPeqList"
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
            // PEQ on or off: Sony's setting row with its switch; under it, the profile chosen last
            SettingItemCheckbox {
                id: peqSwitch
                objectName: "patchmanPeqSwitch"
                onPressedYPosition: Edges.press(peqSwitch, posY)
                onMovedYPosition: Edges.move(peqSwitch, posY)
                onEdgeReleased: Edges.release(peqSwitch)
                onEdgeCanceled: Edges.release(peqSwitch)
                title: PmText.t("Parametric EQ") + panel.pmLang
                description: (panel.selected.length ? panel.selected : PmText.t("No profile selected")) + panel.pmLang
                checked: panel.eqEnabled
                enabled: !panel.busy && panel.backendReady
                onClicked: panel.toggle()
            }
            Item {
                id: profilesLabel
                width: 480
                height: 30 + categoryText.height + categorySep.height
                SCmnLabel {
                    id: categoryText
                    objectName: "patchmanPeqCategory"
                    x: panel.leftMargin
                    y: 30
                    width: 440
                    text: PmText.t("Load profile (.txt)") + panel.pmLang
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Normal
                }
                Image { id: categorySep; anchors.top: categoryText.bottom; source: "qrc:/assets/images/separator_sub.png" }
            }
            Repeater {
                model: panel.profiles
                delegate: ChoiceRow {
                    objectName: "patchmanPeqProfile"
                    radio: true
                    lines: 2
                    chosen: panel.selected === modelData
                    title: modelData
                    enabled: !panel.busy && panel.backendReady
                    dimmed: !panel.backendReady
                    onTapped: panel.request("load", modelData)
                }
            }
            SCmnLabel {
                objectName: "patchmanPeqEmpty"
                visible: !panel.busy && panel.profiles.length === 0
                x: panel.leftMargin
                width: 440
                height: visible ? 84 : 0
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: PmText.t("No .txt profiles in PEQ") + panel.pmLang
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            ChoiceRow {
                objectName: "patchmanPeqRefresh"
                title: PmText.t("Refresh") + panel.pmLang
                enabled: !panel.busy
                dimmed: false
                onTapped: panel.request("refresh", "")
            }
            SCmnLabel {
                objectName: "patchmanPeqMessage"
                x: panel.leftMargin
                width: 440
                height: implicitHeight + 40
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (panel.message.length ? PmText.t(panel.message) : PmText.t("Tap a profile to load and enable it.")) + panel.pmLang
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: flick }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.height < flick.contentHeight
    }
}
