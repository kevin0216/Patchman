import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "UsbDacText.js" as T

// Direct Mode checkbox row in USB DAC Settings
SettingItemCheckbox {
    id: row
    objectName: "patchmanUsbDacDirectMode"
    property string routeUrl: "file:///sys/module/llusbdac/parameters/route"
    property string saveUrl: "file:///data/sony-peq/runtime/usb-dac.txt"
    property bool available: false
    property int route: 0            // 0 Direct, 1 Sony's
    property var reader: null
    property var writer: null
    property var saver: null

    title: T.mode() + viewstyle.empty_string
    description: T.modeRow(available) + viewstyle.empty_string
    checked: available && route === 0
    enabled: available

    function read() {
        if (reader && reader.readyState !== XMLHttpRequest.DONE) return
        // Qt 5.3 keeps every failed file:// request, so reuse one per reader
        var xhr = reader || new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var c = xhr.responseText.charAt(0)
            row.available = c === "0" || c === "1"
            // a read started before a write may still show the old route
            if (row.available && (!row.writer || row.writer.readyState === XMLHttpRequest.DONE))
                row.route = c === "1" ? 1 : 0
        }
        xhr.open("GET", routeUrl)
        xhr.send()
    }

    function setRoute(r) {
        route = r
        var v = r ? "sony\n" : "direct\n"
        var xhr = new XMLHttpRequest()
        writer = xhr
        xhr.open("PUT", routeUrl)
        xhr.send(v)
        var save = new XMLHttpRequest()
        saver = save
        save.open("PUT", saveUrl)
        save.send(v)
    }

    onClicked: if (available) setRoute(route === 0 ? 1 : 0)

    // Read while the page shows (the DAC screen's switch may change it)
    Timer {
        interval: 1000
        repeat: true
        running: row.visible
        triggeredOnStart: true
        onTriggered: row.read()
    }
}
