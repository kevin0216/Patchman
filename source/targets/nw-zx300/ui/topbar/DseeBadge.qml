import QtQuick 2.3

// NW-ZX300 port (r41): Sony's DSEE logo in the status bar while DSEE processes the playback. Loaded by
// Sony's status bar (resource 0x5fefd6, make-patches.py "r2: status bar"), which calls attach() with
// its volumeRect (the format text), the BALANCED badge, the BLUETOOTH / USB AUDIO label and the Loader
// of Patchman's cluster (ui/topbar/RightCluster.qml: Sony's status icons, the play state).
// libpm_dsee.so (native/dsee.cpp) in Sony's sound service writes /tmp/pm-dsee-active: "ultimate"
// (DSEE Ultimate), "hx" (Sony's DSEE HX) or nothing. It says what DSEE processes now: the engine at
// a track's first frame, nothing at once when DSEE refuses a track or leaves the chain, nothing 1-2 s
// after the last frame (a pause, Direct Source turned on).
// - The logo is what the file says, read once a second while there is format text and the status bar
//   is visible, whether the screen is on or off (one small tmpfs read; nothing in the status bar's
//   reach tells the screen's state promptly), and at once when a track changes or playback resumes.
// - One hold: while playback is paused (the cluster's play glyph shows anything but Sony's play
//   icon; the glyph, like the format text, follows the source the bar shows: RightCluster's owner,
//   the player that last started), the logo shown when it paused stays for the same track, so the
//   format text does not move between one row and two at each pause and resume. Resumed, the file is
//   followed again; an empty file read in the first 2 s after resuming (left from the pause: the
//   next frame is published within 0.1 s of it) does not end the hold. The track is known by its
//   format text and Sony's BLUETOOTH / USB AUDIO label: nothing the status bar reaches names it.
// - Direct Source on (Sony's own status icon, stat_sys_source_direct_on.png, in the cluster's icon
//   model): no logo, at once, also while paused.
// - r41: Sony's USB DAC and Bluetooth receiver put no format text in the status bar. The hook's state
//   (/tmp/patchman-app/state, its `func N`: 1 USB DAC, 7 the Bluetooth receiver) is read every 2 s
//   while there is none, and in those two the logo follows the file as for a track (DSEE processes
//   the computer's or the phone's sound on Sony's route; Direct Source, llusbdac's Direct, shows none).
// - Drawn unscaled on whole pixels: the PNGs (ui/topbar/dsee-*.png, made by native/gen-dsee-logos.py)
//   are their on-screen size, DSEE's capitals 10 px high as the badge's lettering at 75%. On row 1
//   right after the badge or the label, or in the badge's own place with neither (the status bar then
//   puts the format text on row 2, as under the badge); centred as a whole on the badge's pill as the
//   status bar draws it, or on where the pill would be. DSEE Ultimate beside a badge or label is two
//   lines (dsee-ultimate.png), in the badge's place one (dsee-ultimate-wide.png).
Image {
    id: badge
    objectName: "patchmanDseeBadge"
    property string url: "file:///tmp/pm-dsee-active"
    property Item bar: null         // Sony's volumeRect: qualityText, qualityHiRes
    property Item balance: null     // Sony's balanceIcon
    property Item label: null       // Sony's outputTypeLabel
    property Item extras: null      // the Loader of Patchman's RightCluster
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
    // r41: Sony's function mode, from the hook (-1 unknown)
    property string funcUrl: "file:///tmp/patchman-app/state"
    property int funcMode: -1
    readonly property bool funcPlays: funcMode === 1 || funcMode === 7
    property var funcReader: null
    function readFunc() {
        if (funcReader && funcReader.readyState !== XMLHttpRequest.DONE && funcReader.readyState !== XMLHttpRequest.UNSENT) return
        var xhr = funcReader || new XMLHttpRequest()      // r42: one object, reopened (see read())
        funcReader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var m = /\bfunc (-?\d+)/.exec(xhr.responseText)
            badge.funcMode = m ? parseInt(m[1]) : -1
        }
        xhr.open("GET", funcUrl + "?r=" + Date.now())
        xhr.send()
    }
    Timer { interval: 2000; repeat: true; running: !!badge.bar && badge.bar.visible && !badge.bar.qualityText.length; onTriggered: badge.readFunc() }
    readonly property bool polling: track !== "" && bar.visible

    // Sony's Source Direct status icon, in the icon model the cluster shows (RightCluster.statusModel)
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

    property string fileState: ""   // the file's last answer: "ultimate", "hx" or ""
    property string held: ""        // the logo kept for heldTrack while paused
    property string heldTrack: ""
    property bool bridge: false     // just resumed: an empty answer does not end the hold yet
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

    // Sony's badge and labels are 114x46 images drawn unscaled (Image.Pad), the pill in the middle
    // (ic_volumebar_*.png in the player, measured): x 12-102 BALANCED, 15-99 Bluetooth, 11-103 USB
    // AUDIO, y 11-35 in all three (hard edges), so centred on y 23; their lettering y 17-30. At the
    // status bar's 75% the pill is 18 px high, centred 20.25 px from its top. The logo starts 8 px
    // (6 px at 75%) after the pill, or at the pill's x 12 without one.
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

    // The request is kept until it finishes (a request only a local variable refers to can be
    // collected, and so cancelled, before it is done); an answer to an older read is dropped.
    // r42: one request object, reopened for each read (Qt 5.3 keeps every request whose file:// read
    // fails, so a new one each time grew the player); a read asked for while one runs follows it, from
    // the event loop (followUp): Qt clears a request's QML context after its last callback, so a
    // request sent again from inside that callback never calls back, and the logo froze (owner's
    // report: DSEE Ultimate still shown with DSEE turned off). A request that has not answered in 3 s
    // is left for a new one.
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
    Timer { interval: 1000; repeat: true; triggeredOnStart: true; running: badge.polling; onTriggered: badge.read() }
    // just resumed: four reads a second until the file names the engine again or the 2 s are over
    Timer { interval: 250; repeat: true; running: badge.polling && badge.bridge; onTriggered: badge.read() }
}
