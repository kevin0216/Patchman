import QtQuick 2.3

// Sony's DSEE logo in the status bar while DSEE processes playback
Image {
    id: badge
    objectName: "patchmanDseeBadge"
    property string url: "file:///tmp/pm-dsee-active"
    property Item bar: null         // Sony's volumeRect: qualityText, qualityHiRes
    property Item balance: null     // Sony's balanceIcon
    property Item label: null       // Sony's outputTypeLabel
    property Item extras: null      // Loader of our RightCluster
    function attach(volumeRect, balanceIcon, outputTypeLabel, clusterLoader) {
        bar = volumeRect
        balance = balanceIcon
        label = outputTypeLabel
        extras = clusterLoader || null
    }
    readonly property Item cluster: extras && extras.item ? extras.item : null
    function findGlyph(row) {
        var kids = row ? row.children : []
        for (var i = 0; i < kids.length; i++)
            if (kids[i].objectName === "compactPlaybackGlyph") return kids[i]
        return null
    }
    readonly property Item glyph: findGlyph(cluster)
    readonly property bool paused: !!glyph && glyph.nativeName !== "" && glyph.nativeName !== "stat_notify_audio_track_play.png"
    readonly property string track: bar && bar.qualityText.length
        ? bar.qualityText + "|" + (bar.qualityHiRes ? "hi" : "") + "|" + (label && label.visible ? String(label.source) : "")
        : bar && funcPlays ? "func" + funcMode : ""
    // Sony's function mode, from the hook (-1 unknown)
    property string funcUrl: "file:///tmp/patchman-app/state"
    property int funcMode: -1
    readonly property bool funcPlays: funcMode === 1 || funcMode === 7
    property var funcReader: null
    function readFunc() {
        if (funcReader && funcReader.readyState !== XMLHttpRequest.DONE && funcReader.readyState !== XMLHttpRequest.UNSENT) return
        var xhr = funcReader || new XMLHttpRequest()      // reuse one request (see read())
        funcReader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var m = /\bfunc (-?\d+)/.exec(xhr.responseText)
            badge.funcMode = m ? parseInt(m[1]) : -1
        }
        xhr.open("GET", funcUrl + "?r=" + Date.now())
        xhr.send()
    }
    Timer { interval: 2000; repeat: true; running: badge.screenLit && !!badge.bar && badge.bar.visible && !badge.bar.qualityText.length; onTriggered: badge.readFunc() }
    readonly property bool polling: track !== "" && bar.visible
    // now and then with the screen off (the logo of a paused song is held)
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    onScreenLitChanged: if (screenLit && polling) read()

    // Sony's Source Direct status icon (RightCluster.statusModel)
    property bool sourceDirect: false
    function scanIcons() {
        var on = false
        for (var i = 0; i < icons.count; i++) {
            var row = icons.itemAt(i)
            if (row && row.direct) on = true
        }
        sourceDirect = on
    }
    Timer { id: iconScan; interval: 0; onTriggered: badge.scanIcons() }
    Repeater {
        id: icons
        model: badge.cluster && badge.cluster.statusModel ? badge.cluster.statusModel : null
        onItemAdded: iconScan.restart()
        onItemRemoved: iconScan.restart()
        delegate: Item {
            width: 0; height: 0; visible: false
            readonly property bool direct: Number(QmlIntRole) === 1 && Number(ParamIntFrameSize) > 0
                                           && String(ParamAnimationImageRole) === "stat_sys_source_direct_on.png"
            onDirectChanged: iconScan.restart()
        }
    }

    property string fileState: ""   // file's last answer: "ultimate", "hx" or ""
    property string held: ""        // logo kept for heldTrack while paused
    property string heldTrack: ""
    property bool bridge: false     // just resumed, an empty answer doesn't end the hold yet
    readonly property bool holding: held !== "" && heldTrack === track && (paused || bridge)
    readonly property string engine: track === "" || sourceDirect ? "" : holding ? held : fileState
    function take(answer) {
        fileState = answer
        if (answer !== "") bridge = false
        if (!paused && !bridge) { held = answer; heldTrack = track }
    }
    onTrackChanged: { held = ""; heldTrack = ""; bridge = false; if (polling) read() }
    onPausedChanged: {
        if (paused || held === "" || heldTrack !== track) return
        bridge = true
        bridgeEnd.restart()
        read()
    }
    onSourceDirectChanged: { if (sourceDirect) held = ""; if (polling) read() }
    Timer {
        id: bridgeEnd
        interval: 2000
        onTriggered: { badge.bridge = false; if (!badge.paused) { badge.held = badge.fileState; badge.heldTrack = badge.track } }
    }

    // Logo position beside Sony's badges
    function inkEnd(item) {
        if (!item || !item.visible) return 0
        var s = String(item.source)
        return s.indexOf("bluetooth") >= 0 ? 99 : s.indexOf("usb_audio") >= 0 ? 103 : 102
    }
    readonly property int labelEnd: Math.max(inkEnd(balance), inkEnd(label))
    x: balance ? Math.round(balance.x + (labelEnd > 0 ? labelEnd + 8 : 12) * balance.scale) : 0
    y: balance ? Math.round(balance.y + 23 * balance.scale - height / 2) : 0
    visible: engine !== "" && status === Image.Ready
    source: engine === "ultimate" ? (labelEnd > 0 ? "dsee-ultimate.png" : "dsee-ultimate-wide.png")
          : engine === "hx" ? "dsee-hx.png" : ""

    // Reuse one request, a read asked during one runs later (followUp)
    property var reader: null
    property bool readerBusy: false
    property bool readAgain: false
    property double busySince: 0
    property int serial: 0
    function read() {
        if (readerBusy) {
            if (Date.now() - busySince < 3000) { readAgain = true; return }
            reader = null
        }
        var xhr = reader || new XMLHttpRequest()
        reader = xhr
        var mine = ++serial
        readerBusy = true
        busySince = Date.now()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            badge.readerBusy = false
            if (mine === badge.serial && badge.polling) {
                var c = xhr.responseText.charAt(0)
                badge.take(c === "u" ? "ultimate" : c === "h" ? "hx" : "")
            }
            if (badge.readAgain) { badge.readAgain = false; followUp.restart() }
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
    }
    onPollingChanged: if (!polling) serial++
    Timer { id: followUp; interval: 0; onTriggered: if (badge.polling) badge.read() }
    Timer { interval: badge.screenLit ? 1000 : 5000; repeat: true; triggeredOnStart: true; running: badge.polling; onTriggered: badge.read() }
    // Just resumed: 4 reads a second for up to 2 s
    Timer { interval: 250; repeat: true; running: badge.polling && badge.bridge; onTriggered: badge.read() }
}
