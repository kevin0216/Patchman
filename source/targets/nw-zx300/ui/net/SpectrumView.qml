import QtQuick 2.3
import "Spectrum.js" as Sp

// Sony's SpectrumAnalyzer in place of the artwork on Now Playing
Item {
    id: view
    objectName: "patchmanNetSpectrum"
    property var net: null
    property string analyzerUrl: "qrc:/components/SpectrumAnalyzer.qml"   // tests use a stand-in
    property var analyzer: null          // Sony's SpectrumAnalyzer (false = not loadable)
    // Sony's component draws 480 x 334 but its height says 24
    readonly property real naturalWidth: 480
    readonly property real naturalHeight: 334
    property real room: naturalHeight    // height Now Playing gives it
    readonly property real fit: Math.max(0.1, Math.min(1, room / naturalHeight))
    width: naturalWidth
    height: room
    property bool frozen: false
    readonly property int frameMs: 33
    // for tests: frames drawn, timer firings, files read
    property int updates: 0
    property int ticks: 0
    property int reads: 0

    Item {
        id: holder
        width: view.naturalWidth
        height: view.naturalHeight
        anchors.centerIn: parent
        scale: view.fit
    }
    function make() {
        if (analyzer !== null) return
        var c = Qt.createComponent(analyzerUrl)
        analyzer = c.status === Component.Ready ? c.createObject(holder) : null
        if (!analyzer) {
            console.log("Patchman: Sony's spectrum analyzer unavailable: " + c.errorString())
            analyzer = false
        }
    }
    onVisibleChanged: if (visible) { make(); restart() }
    Component.onCompleted: if (visible) make()

    ////////////
    // Frames //
    ////////////
    property var model: Sp.create()
    property var queued: []
    property bool resting: true          // nothing shown or read, timer stops
    property var shownBars: []
    property var shownPeaks: []
    property real lastTick: 0
    property string place: ""            // position and opacity at the last frame
    function restart() {
        model = Sp.create()
        queued = []
        resting = true
        shownBars = []
        lastTick = 0
        show(Sp.step(model, []))
    }
    function show(f) {
        var same = shownBars.length === f.bars.length
        for (var i = 0; same && i < f.bars.length; i++)
            if (f.bars[i] !== shownBars[i] || f.peaks[i] !== shownPeaks[i]) same = false
        if (same) return
        shownBars = f.bars
        shownPeaks = f.peaks
        updates++
        if (analyzer) analyzer.frameUpdate(f.bars, f.peaks)
    }
    // still at the last frame's place and opacity
    function stillHere() {
        var p = mapToItem(null, 0, 0), o = 1
        for (var it = view; it; it = it.parent) o *= it.opacity
        var now = p.x + " " + p.y + " " + o
        var same = now === place
        place = now
        return same
    }
    function tick() {
        ticks++
        var now = Date.now()
        var ms = lastTick ? Math.max(1, Math.min(100, now - lastTick)) : Sp.TICK_MS
        lastTick = now
        if (!stillHere()) return             // page moving, keep the picture
        var q = queued
        queued = []
        show(Sp.step(model, q, ms))
        var still = Sp.atRest(model)
        resting = still && !reading
        if (reading) read()
        ticker.interval = still && now - lastNew > 1000 ? 500 : frameMs
    }
    Timer {
        id: ticker
        interval: view.frameMs
        repeat: true
        running: view.visible && !view.frozen && (view.reading || !view.resting)
        onTriggered: view.tick()
    }
    onFrozenChanged: {
        if (frozen) return
        // Restart from here (queued levels are stale, frozen time is no fall)
        queued = []
        lastTick = 0
        place = ""
        longFrozen = false
    }

    ////////////
    // Levels //
    ////////////
    // Only with the screen lit (net.lit)
    readonly property bool playing: visible && !!net && net.playing && net.lit !== false
    readonly property bool reading: playing && !frozen
    property bool longFrozen: false
    Timer { interval: 3000; running: view.frozen && view.playing; onTriggered: view.longFrozen = true }
    readonly property bool wanted: playing && !longFrozen
    property string source: ""           // file of the last levels
    property string lastSeq: ""
    property real lastNew: 0             // time of the last new frame
    property real probed: 0              // last spectrum-dsp try while reading netplayd's
    property bool told: false            // netplayd told "spectrum on"
    function tell(on) {
        if (!net || told === on) return
        told = on
        net.setSpectrum(on)
    }
    onWantedChanged: tell(wanted)
    onReadingChanged: if (reading) { resting = false; lastNew = Date.now(); ticker.interval = frameMs }
    Component.onDestruction: { try { if (told && net) net.setSpectrum(false) } catch (e) { } }
    // netplayd forgets "spectrum on" after a minute
    Timer {
        interval: 20000
        repeat: true
        running: view.wanted
        onTriggered: { view.told = false; view.tell(true) }
    }
    // pmlevel's levels first, else netplayd's (retry pmlevel every second)
    function read() {
        if (source === "spectrum" && Date.now() - probed < 1000) { readFile("spectrum", false); return }
        if (source === "spectrum") probed = Date.now()
        readFile("spectrum-dsp", true)
    }
    // Qt 5.3 keeps every failed request, so reuse the readers
    property var dspReader: null
    property var ownReader: null
    property int readers: 0
    function readFile(name, orElse) {
        reads++
        if (orElse && !dspReader) { dspReader = new XMLHttpRequest(); readers++ }
        if (!orElse && !ownReader) { ownReader = new XMLHttpRequest(); readers++ }
        var x = orElse ? dspReader : ownReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !view) return   // page closed meanwhile
            var v = (x.responseText || "").trim().split(" ")
            if (v.length < 1 + Sp.BANDS) { if (orElse) view.readFile("spectrum", false); return }
            view.source = name
            if (v[0] === view.lastSeq) return
            view.lastSeq = v[0]
            var f = []
            for (var i = 0; i < Sp.BANDS; i++) {
                var l = parseInt(v[1 + i], 10)
                f.push(isNaN(l) ? -81 : Math.max(-81, l))
            }
            var q = view.queued
            if (q.length < 8) q.push(f)
            view.lastNew = Date.now()
        }
        x.open("GET", net.dir + name + "?r=" + Date.now())
        x.send()
    }
}
