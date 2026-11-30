import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "UsbDacText.js" as T

// NW-ZX300 port r40: Patchman's part of Sony's USB DAC screen (0x679458 loads it over the page).
//
// - The Direct switch, Sony's own (SourceDirectSwitchButton, as on Sony's sound settings pages),
//   at the right of the title: on, USB DAC mode uses llusbdac (straight to the DAC, low latency,
//   no Sony sound processing); off, Sony's own USB DAC (Sony's sound processing: DSEE, EQ and the
//   other effects, about 0.2 s more delay). It writes llusbdac's route parameter, which applies at
//   once (llusbdac enables the gadget again, as Sony does when it switches modes), and
//   /data/sony-peq/runtime/usb-dac.txt, read at the next start. It shows only while llusbdac is
//   loaded; without it the screen is Sony's.
// - While llusbdac is the route, Sony's USB DAC service gets nothing to show, so this item writes
//   Sony's format line ("PCM 96 kHz", as Sony writes it) and feeds Sony's level meter through the
//   page's own frameUpdate(), from llusbdac's meter line (route, state, rate, bits, peaks; reading
//   it takes the peaks), read 25 times a second while the page is visible. On Sony's route it
//   touches neither: Sony's service drives them.
// - r41: while llusbdac is the route the meter is Patchman's alone: the page (0x679458) skips Sony's
//   own updates while pmMeter is set (Sony's idle service blanked the meter between this item's
//   frames: it flickered), and this item draws through pmFrameUpdate. A read that fails or comes
//   back short counts as a miss; the meter is left to Sony only after three in a row (about 0.1 s).
Item {
    id: pm
    objectName: "patchmanUsbDac"
    property var page: null          // Sony's screen (dacScreenBase): streamingInfo, frameUpdate()
    property var titleItem: null     // Sony's title area, for the switch's place
    property string meterUrl: "file:///sys/module/llusbdac/parameters/meter"
    property string routeUrl: "file:///sys/module/llusbdac/parameters/route"
    property string saveUrl: "file:///data/sony-peq/runtime/usb-dac.txt"

    property bool available: false   // llusbdac is loaded
    property int route: 0            // the setting: 0 Direct (llusbdac), 1 Sony's
    property int bound: -1           // the route USB DAC mode uses now
    property int llState: 0          // llusbdac: 0 off, 1 idle, 2 host streaming, 3 playing
    property int rate: 0
    property bool ours: available && bound === 0 && llState >= 1
    property bool playing: ours && llState >= 2 && rate > 0
    property string note: ""         // for 4 s after the switch changes
    property real shownL: -100       // dBFS as drawn: rises at once, falls at 20 dB a second
    property real shownR: -100
    property int holdL: 0            // peak hold, in segments
    property int holdR: 0
    property double holdAtL: 0
    property double holdAtR: 0
    property double lastTick: 0
    property bool blank: true        // the meter shows nothing
    property var reader: null
    property var writer: null
    property var saver: null
    property int misses: 0           // r41: failed or short reads in a row

    anchors.fill: parent

    // r41: the meter is Patchman's while llusbdac plays; Sony's updates are drawn again otherwise
    function owns(on) { if (page && page.pmMeter !== undefined) page.pmMeter = on }
    function draw(level, hold) {
        if (!page) return
        if (page.pmFrameUpdate !== undefined) page.pmFrameUpdate(level, hold)
        else page.frameUpdate(level, hold)
    }
    onOursChanged: if (ours) owns(true)
    onPageChanged: owns(ours)

    // a failed or short read: only the third in a row counts as llusbdac gone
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

    // Leaves Sony's line and meter as Sony's service sets them (Sony's route, or llusbdac gone).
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
        // Sony's PeakMeter: index 0 lights all 31 segments, 31 or more none; the hold mark of
        // segment n (from the left) is index 31 - n.
        draw([31 - nL, 31 - nR], [holdL > 0 ? 31 - holdL : 32, holdR > 0 ? 31 - holdR : 32])
        blank = nL === 0 && nR === 0 && holdL === 0 && holdR === 0
    }

    function poll() {
        if (reader && reader.readyState !== XMLHttpRequest.DONE) return
        // r42: one request object per reader, reopened for each read: Qt 5.3 keeps every request whose
        // file:// read fails (the module not loaded), so a new one each time grew the player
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
        interval: 40
        repeat: true
        running: pm.page !== null && pm.page.visible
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
