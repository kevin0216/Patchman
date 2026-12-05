import QtQuick 2.3
import "Spectrum.js" as Sp

// NW-ZX300 port r41: the spectrum analyzer on the network player's Now Playing, Sony's own: Sony's
// SpectrumAnalyzer (qrc:/components/SpectrumAnalyzer.qml, its Spectrum Analyzer screen's: 12 bars of
// 31 segments over Sony's band values, 50 Hz to 16 kHz and the gold HIGH band) made here and fed as
// Sony's player feeds it (Spectrum.js). It takes the artwork's place, as on Sony's screen
// (NowPlaying.qml); in less room than its 334 px it is drawn smaller.
// The levels: Sony's own analyzer's while the sound goes through Sony's sound service (pmlevel's
// <dir>spectrum-dsp, after DSEE HX and the EQs), else netplayd's (<dir>spectrum, from what it plays):
// "SEQ L1 … L12", in step with the sound, 30 a second. Each frame here (one timer, about 30 a second
// as the levels come) draws what came since the last and reads the file again; twice a second when
// nothing new comes and nothing is left to fall. The levels are drawn as they come (r42, owner: r41
// took YouTube's loudness normalisation, netplayd's meterGain, off them and the level meter's).
// Nothing at all while the page moves: `frozen` (Now Playing: a panel coming or over it, a finger
// dragging, Now Playing sliding or the page disabled), and a frame skipped whenever the view has
// moved or faded since the last (the page's own moves): the picture stays as it was. netplayd
// measures while it is shown and something plays ("spectrum on", said again every 20 s; it lapses
// after a minute), not after 3 s frozen ("spectrum off").
Item {
    id: view
    objectName: "patchmanNetSpectrum"
    property var net: null
    property string analyzerUrl: "qrc:/components/SpectrumAnalyzer.qml"   // (tests: a stand-in)
    property var analyzer: null          // Sony's SpectrumAnalyzer (false: not loadable)
    // Sony's component draws 480 x 334, the bars (310) and the band values under them (24); its own
    // height says 24 (it adds its Repeater's 0 to the values' 24)
    readonly property real naturalWidth: 480
    readonly property real naturalHeight: 334
    property real room: naturalHeight    // the height Now Playing gives it
    readonly property real fit: Math.max(0.1, Math.min(1, room / naturalHeight))
    width: naturalWidth
    height: room
    property bool frozen: false
    readonly property int frameMs: 33
    // (tests: frames drawn, timer firings, files read)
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

    // ---- the frames ------------------------------------------------------------------------
    property var model: Sp.create()
    property var queued: []
    property bool resting: true          // nothing shown, nothing read: the timer stops
    property var shownBars: []
    property var shownPeaks: []
    property real lastTick: 0
    property string place: ""            // where the view was at the last frame (position, opacity)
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
    // the view where it was at the last frame, as opaque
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
        if (!stillHere()) return             // (the page moving: the picture stays)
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
        // again from here: what came meanwhile is old, and the time frozen is not a fall
        queued = []
        lastTick = 0
        place = ""
        longFrozen = false
    }

    // ---- the levels ------------------------------------------------------------------------
    // r49: and the screen lit (net.lit): with it off netplayd measures nothing, and the view rests
    readonly property bool playing: visible && !!net && net.playing && net.lit !== false
    readonly property bool reading: playing && !frozen
    property bool longFrozen: false
    Timer { interval: 3000; running: view.frozen && view.playing; onTriggered: view.longFrozen = true }
    readonly property bool wanted: playing && !longFrozen
    property string source: ""           // the file the levels came from last
    property string lastSeq: ""
    property real lastNew: 0             // when a new frame came last
    property real probed: 0              // when spectrum-dsp was tried last while reading netplayd's
    property bool told: false            // netplayd was told "spectrum on"
    function tell(on) {
        if (!net || told === on) return
        told = on
        net.setSpectrum(on)
    }
    onWantedChanged: tell(wanted)
    onReadingChanged: if (reading) { resting = false; lastNew = Date.now(); ticker.interval = frameMs }
    Component.onDestruction: { try { if (told && net) net.setSpectrum(false) } catch (e) { } }
    // (netplayd forgets "spectrum on" a minute after the last)
    Timer {
        interval: 20000
        repeat: true
        running: view.wanted
        onTriggered: { view.told = false; view.tell(true) }
    }
    // Sony's own levels first (pmlevel's, while there are any); netplayd's, trying Sony's again
    // once a second
    function read() {
        if (source === "spectrum" && Date.now() - probed < 1000) { readFile("spectrum", false); return }
        if (source === "spectrum") probed = Date.now()
        readFile("spectrum-dsp", true)
    }
    // r42: two request objects, opened again for each read (spectrum-dsp, and netplayd's spectrum
    // when it is not there): Qt 5.3 keeps every XMLHttpRequest whose read fails for good, and these
    // files come and go (between songs, while a song loads): a new one each read added up to 60 a
    // second. `readers`: request objects made (tests)
    property var dspReader: null
    property var ownReader: null
    property int readers: 0
    function readFile(name, orElse) {
        reads++
        if (orElse && !dspReader) { dspReader = new XMLHttpRequest(); readers++ }
        if (!orElse && !ownReader) { ownReader = new XMLHttpRequest(); readers++ }
        var x = orElse ? dspReader : ownReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !view) return   // (gone since: its page closed)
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
