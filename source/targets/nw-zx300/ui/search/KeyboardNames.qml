import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "Keyboards.js" as Kb

// Patchman NW-ZX300 port r42: Device Settings' Text Input row (Sony's screen, resource 0x65ad72,
// loads this file as pmKbNames).
//  * `names`: the keyboards checked, for the row's description ("注音、倉頡輸入法"); empty without
//    keyboards.txt, Sony's own description then. Sony keeps its screens alive: the file is read
//    again whenever the screen shows and every second while it is visible.
//  * The row shows in every language (owner's report). Sony has a Text Input screen only in its
//    Chinese languages (isAvailableIME); elsewhere the row opens this page instead: Sony's title
//    and "Keyboard" heading (Sony translates both in all its languages) and the same checkboxes
//    (KeyboardChoices.qml, without Sony's model). Sony's Back closes it (closePeqPanel, as for
//    Patchman's pages in Settings).
Item {
    id: state
    objectName: "patchmanKeyboardNames"
    property string url: Kb.LIST_URL
    property string names: ""
    property var reader: null
    property var page: null
    function read() {
        if (reader && reader.readyState !== XMLHttpRequest.DONE) return
        var xhr = new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            state.names = Kb.names(Kb.parse(xhr.responseText))
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
    }
    onVisibleChanged: if (visible) read()
    Timer { interval: 1000; repeat: true; running: state.visible; onTriggered: state.read() }
    Component.onCompleted: read()

    function open() {
        if (page) return
        var screen = parent ? parent.parent : null      // the Loader's parent: Sony's screen
        page = pageComponent.createObject(screen || state, {url: url})
    }
    // Sony's Back: true when it closed the page.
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
            objectName: "patchmanKeyboardPage"
            property alias url: choices.url
            anchors.fill: parent
            z: 1000
            color: viewstyle.bgcolor.D1
            MouseArea { anchors.fill: parent }
            ScreenTitleArea {
                id: title
                titleText: qsTranslate("IMESetting", "990000") + viewstyle.empty_string
                visibleMusicLibraryTopicon: false
                fontWeight: Font.Light
            }
            SettingItemCategory {
                id: category
                y: title.height
                title: qsTranslate("IMESetting", "990007") + viewstyle.empty_string
            }
            KeyboardChoices {
                id: choices
                y: category.y + category.height
            }
        }
    }
}
