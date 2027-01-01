import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "UsbDacText.js" as T

// Our part of Sony's USB DAC screen, shown while llusbdac is loaded
Item {
    id: pm
    objectName: "patchmanUsbDac"
    // Backlight on, looked at only while the page is up
    property bool screenLit: true
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property var litReader: null
    property var page: null          // Sony's screen (dacScreenBase): streamingInfo, frameUpdate()
    property var titleItem: null     // Sony's title area, for the switch's place
    property string meterUrl: "file:///sys/module/llusbdac/parameters/meter"
    property string routeUrl: "file:///sys/module/llusbdac/parameters/route"
    property string saveUrl: "file:///data/sony-peq/runtime/usb-dac.txt"

    property bool available: false   // llusbdac is loaded
    property int route: 0            // setting: 0 Direct (llusbdac), 1 Sony's
    property int bound: -1           // route USB DAC mode uses now
    property int llState: 0          // llusbdac: 0 off, 1 idle, 2 host streaming, 3 playing
    property int rate: 0
    property bool ours: available && bound === 0 && llState >= 1
    property bool playing: ours && llState >= 2 && rate > 0
    property string note: ""         // for 4 s after the switch changes
    property real shownL: -100       // dBFS as drawn: rises at once, falls 20 dB a second
    property real shownR: -100
    property int holdL: 0            // peak hold, in segments
    property int holdR: 0
    property double holdAtL: 0
    property double holdAtR: 0
    property double lastTick: 0
    property bool blank: true        // meter shows nothing
    property var reader: null
    property var writer: null
    property var saver: null
    property int misses: 0           // failed or short reads in a row

    anchors.fill: parent

    // meter is ours while llusbdac plays, Sony's updates drawn otherwise
    function owns(on) { if (page && page.pmMeter !== undefined) page.pmMeter = on }
    function draw(level, hold) {
        if (!page) return
        if (page.pmFrameUpdate !== undefined) page.pmFrameUpdate(level, hold)
        else page.frameUpdate(level, hold)
    }
    onOursChanged: if (ours) owns(true)
    onPageChanged: owns(ours)

    // failed or short read: only the third in a row counts as llusbdac gone
    function missed() {
        if (++misses < 3) return
        available = false
        release()
    }

    function apply(text) {
        var f = String(text).replace(/\s+$/, "").split(" ")
        if (f.length < 7) {
            missed()
            return
        }
        misses = 0
        available = true
        bound = parseInt(f[0])
        llState = parseInt(f[1])
        rate = parseInt(f[2])
        if (!writer || writer.readyState === XMLHttpRequest.DONE) route = parseInt(f[6])
        if (!ours) {
            release()
            return
        }
        if (page && note === "") page.streamingInfo = playing ? T.format(rate) : ""
        meter(T.dbfs(parseFloat(f[4])), T.dbfs(parseFloat(f[5])))
    }

    // Leave Sony's line and meter to Sony (Sony's route, or llusbdac gone)
    function release() {
        if (blank) { owns(false); return }
        blank = true
        shownL = shownR = -100
        holdL = holdR = 0
        if (page) {
            if (note === "") page.streamingInfo = ""
            draw([32, 32], [32, 32])
        }
        owns(false)
    }

    function meter(dbL, dbR) {
        var now = Date.now()
        var dt = lastTick ? Math.min(0.5, (now - lastTick) / 1000) : 0
        lastTick = now
        if (!playing) {
            dbL = dbR = -100
        }
        shownL = Math.max(dbL, shownL - 20 * dt)
        shownR = Math.max(dbR, shownR - 20 * dt)
        var nL = T.segments(shownL), nR = T.segments(shownR)
        if (nL >= holdL || now - holdAtL > 1500) { holdL = nL; holdAtL = now }
        if (nR >= holdR || now - holdAtR > 1500) { holdR = nR; holdAtR = now }
        // Sony's PeakMeter: index 0 lights all 31 segments, 31+ none
        draw([31 - nL, 31 - nR], [holdL > 0 ? 31 - holdL : 32, holdR > 0 ? 31 - holdR : 32])
        blank = nL === 0 && nR === 0 && holdL === 0 && holdR === 0
    }

    function poll() {
        if (reader && reader.readyState !== XMLHttpRequest.DONE) return
        // Qt 5.3 keeps every failed file:// request, so reuse one per reader
        var xhr = reader || new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            if (xhr.responseText) pm.apply(xhr.responseText)
            else pm.missed()
        }
        xhr.open("GET", meterUrl)
        xhr.send()
    }

    function readLit() {
        var x = litReader || new XMLHttpRequest()
        litReader = x
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.DONE) pm.screenLit = !/^\s*0\s*$/.test(x.responseText)
        }
        x.open("GET", brightnessUrl + "?r=" + Date.now())
        x.send()
    }

    function setRoute(r) {
        route = r
        note = r ? T.sony() : T.direct()
        noteTimer.restart()
        if (page) page.streamingInfo = note
        var xhr = new XMLHttpRequest()
        writer = xhr
        xhr.open("PUT", routeUrl)
        xhr.send(r ? "sony\n" : "direct\n")
        var save = new XMLHttpRequest()
        saver = save
        save.open("PUT", saveUrl)
        save.send(r ? "sony\n" : "direct\n")
    }

    Timer {
        id: noteTimer
        interval: 4000
        onTriggered: {
            pm.note = ""
            if (pm.page) pm.page.streamingInfo = pm.playing ? T.format(pm.rate) : ""
        }
    }

    Timer {
        objectName: "patchmanUsbDacLit"
        interval: pm.screenLit ? 3000 : 1000
        repeat: true
        running: pm.page !== null && pm.page.visible
        triggeredOnStart: true
        onTriggered: pm.readLit()
    }
    Timer {
        objectName: "patchmanUsbDacPoll"
        // quick only while there is a level to draw
        interval: pm.playing || !pm.blank ? 40 : 200
        repeat: true
        running: pm.page !== null && pm.page.visible && pm.screenLit
        triggeredOnStart: true
        onTriggered: pm.poll()
    }

    SourceDirectSwitchButton {
        id: directSwitch
        objectName: "patchmanUsbDacDirect"
        visible: pm.available
        x: pm.width - width
        y: pm.titleItem ? pm.titleItem.y + Math.max(0, (pm.titleItem.height - height) / 2) : 0
        checked: pm.route === 0
        onClicked: pm.setRoute(pm.route === 0 ? 1 : 0)
    }
}
