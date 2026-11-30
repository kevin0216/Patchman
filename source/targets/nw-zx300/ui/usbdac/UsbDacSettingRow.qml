import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "UsbDacText.js" as T

// NW-ZX300 port r41: Settings > Function Settings > USB DAC Settings > Direct Mode, one of Sony's
// own checkbox rows with a description, under Sony's "Charge from connected device" (the page,
// resource 0x67aa94, stacks its rows in a Column and loads this file with one Loader line).
//
// It is the same setting as the Direct switch on Sony's USB DAC screen (UsbDacPage.qml): on, USB
// DAC mode plays through llusbdac (straight to the DAC, low latency, none of Sony's sound
// processing); off, Sony's own USB DAC (DSEE, EQ and the other effects, about 0.2 s later). It
// reads and writes llusbdac's route parameter ("0" direct, "1" Sony's; a change applies at once,
// also while USB DAC mode is on) and saves the choice in /data/sony-peq/runtime/usb-dac.txt for
// the next start, as the switch does. Without llusbdac (llusbdac-off, a failed load, a HOLD start)
// the row is greyed and says Sony's own USB DAC is in use.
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
        // r42: one request object per reader, reopened for each read: Qt 5.3 keeps every request whose
        // file:// read fails (the module not loaded), so a new one each time grew the player
        var xhr = reader || new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var c = xhr.responseText.charAt(0)
            row.available = c === "0" || c === "1"
            // A read that started before a write may still show the old route.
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

    // Read while the page shows: the USB DAC screen's switch may have changed it meanwhile.
    Timer {
        interval: 1000
        repeat: true
        running: row.visible
        triggeredOnStart: true
        onTriggered: row.read()
    }
}
