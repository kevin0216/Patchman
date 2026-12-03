import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "i18n/PatchmanText.js" as PmText
import "common"

// Nextman r45 (owner's request): Settings > Sorting Options laid out as Sony's own list screens, from
// Sony's parts (ScreenTitleArea, the category label with Sony's sub separator, Sony's radio rows), with
// Sony's edge glow. It replaces v1.5.1's page and its own Back button: Sony's Back key closes it
// (Settings' closePeqPanel, v1.5.1's, which waits while a choice is being saved). What it does is
// v1.5.1's, unchanged: the album order inside an artist (newest or oldest first, A–Z, Z–A), saved to
// album-sort.txt and read back. Installed where v1.5.1's is ($ROOT/ui/SortingOptions.qml), so its
// imports are relative to ui/.
Rectangle {
    id: panel
    objectName: "patchmanSortingOptions"
    color: typeof viewstyle !== "undefined" ? viewstyle.bgcolor.D1 : "black"
    signal closed()
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    property string preferenceUrl: "file:///data/sony-peq/runtime/album-sort.txt"
    property string selected: "newest"
    property bool ready: false
    property bool saving: false
    property string message: ""
    property int generation: 0
    property var request: null
    readonly property var choices: ["newest", "oldest", "az", "za"]
    readonly property var labels: ["Newest first", "Oldest first", "A–Z", "Z–A"]
    readonly property int leftMargin: 20

    function read(done) {
        var xhr = new XMLHttpRequest()
        request = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                done(xhr.responseText.replace(/^\s+|\s+$/g, ""))
        }
        xhr.open("GET", preferenceUrl + "?r=" + Date.now())
        xhr.send()
    }
    function load() {
        var serial = ++generation
        timeout.start()
        read(function(value) {
            if (generation !== serial) return
            timeout.stop()
            selected = choices.indexOf(value) >= 0 ? value : "newest"
            ready = true
        })
    }
    function select(value) {
        if (!ready || saving || choices.indexOf(value) < 0) return
        saving = true
        message = ""
        var serial = ++generation
        var xhr = new XMLHttpRequest()
        request = xhr
        timeout.start()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || generation !== serial) return
            read(function(actual) {
                if (generation !== serial) return
                timeout.stop()
                saving = false
                if (actual === value) {
                    selected = value
                    message = "Saved. Open an artist to use this order."
                } else message = "Could not save. Please try again."
            })
        }
        xhr.open("PUT", preferenceUrl)
        xhr.send(value + "\n")
    }
    Component.onCompleted: load()
    Component.onDestruction: {
        generation++
        timeout.stop()
        if (request) request.abort()
    }
    Timer {
        id: timeout
        interval: 3000
        onTriggered: {
            generation++
            if (request) request.abort()
            saving = false
            ready = true
            message = "Setting timed out. Please try again."
        }
    }

    MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanSortingTitle"
        z: 11
        titleText: PmText.t("Sorting Options") + panel.pmLang
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
    }

    Flickable {
        id: flick
        objectName: "patchmanSortingList"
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
                    objectName: "patchmanSortingCategory"
                    x: panel.leftMargin
                    y: 30
                    width: 440
                    text: PmText.t("Albums inside an artist") + panel.pmLang
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Normal
                }
                Image { id: categorySep; anchors.top: categoryText.bottom; source: "qrc:/assets/images/separator_sub.png" }
            }
            Repeater {
                model: panel.labels
                delegate: ChoiceRow {
                    objectName: "sortChoice" + index
                    radio: true
                    chosen: panel.selected === panel.choices[index]
                    title: PmText.t(modelData) + panel.pmLang
                    enabled: panel.ready && !panel.saving
                    dimmed: !panel.ready
                    onTapped: panel.select(panel.choices[index])
                }
            }
            SCmnLabel {
                objectName: "patchmanSortingMessage"
                x: panel.leftMargin
                width: 440
                height: implicitHeight + 40
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (panel.message.length ? PmText.t(panel.message) : PmText.t("Albums without a year stay at the end of year order.")) + panel.pmLang
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: flick }
}
