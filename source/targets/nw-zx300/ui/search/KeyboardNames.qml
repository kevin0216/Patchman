import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "Keyboards.js" as Kb

// Device Settings' Text Input row
Item {
    id: state
    objectName: "patchmanKeyboardNames"
    property string url: Kb.LIST_URL
    property string names: ""
    property var reader: null
    property var page: null
    function read() {
        // Qt 5.3 keeps every failed request, so reuse one (a missing file may never answer)
        var xhr = reader || new XMLHttpRequest()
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
        var screen = parent ? parent.parent : null      // Loader's parent: Sony's screen
        page = pageComponent.createObject(screen || state, {url: url})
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
