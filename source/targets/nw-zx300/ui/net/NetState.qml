import QtQuick 2.3
import "NetText.js" as Tn

// Network player state from netplayd
Item {
    id: net
    visible: false
    property string dir: "file:///tmp/patchman-net/"
    ///////////
    // State //
    ///////////
    // Twice a second while it plays on a lit screen, plus a few quick reads after each command
    property int interval: playing && screenLit ? 500 : 1000
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    // read only while polling, reads at once when turned on again
    property bool polling: true
    property var s: ({})
    property bool installed: false
    readonly property string st: s.st || "stopped"
    readonly property bool active: st === "playing" || st === "loading" || st === "paused"
    readonly property bool playing: st === "playing" || st === "loading"
    readonly property string src: s.src || ""
    // owner: whose player played last, "sony" / "net"
    readonly property string owner: s.owner === "net" || s.owner === "sony" ? s.owner : ""
    readonly property bool usbDac: !!s.usbdac && owner === "sony"
    readonly property bool btReceiver: !!s.btrx && owner === "sony"
    readonly property string title: s.t || ""
    readonly property string artist: s.a || ""
    readonly property string album: s.al || ""
    readonly property string art: s.artf || ""
    readonly property real pos: s.pos || 0
    readonly property real dur: s.dur || 0
    readonly property string message: s.msg || ""
    readonly property string format: s.fmt || ""
    // "sony" when the sound goes through Sony's sound service
    readonly property string outPath: s.out || ""
    readonly property bool hiRes: !!s.hires
    readonly property int want: s.want || 0
    readonly property int queueIndex: s.idx || 0
    readonly property int queueLength: s.qlen || 0
    readonly property int queueVersion: s.qv || 0   // bumps on a song move or favourite change
    readonly property bool dlnaOn: s.dlna === undefined ? true : !!s.dlna
    readonly property string dlnaName: s.dlnaName || "Walkman NW-ZX300"
    readonly property bool online: !!s.net
    // network change count and run id, NetHome reloads on either
    readonly property int netEpoch: s.netEpoch || 0
    readonly property string run: s.run || ""
    // YouTube sign-in (pair.rs)
    readonly property bool signedIn: !!s.signedIn
    readonly property string account: s.account || ""
    readonly property bool needPrepare: !!s.needPrepare
    // signed in, page opens only if the player needs preparing
    readonly property bool signInValid: !!s.signInValid
    readonly property bool signInRefused: !!s.signInRefused
    // last unplayable format and a count (NetHome shows one dialog each)
    readonly property string unplayable: s.unplayable || ""
    readonly property int unplayableSeq: s.unplayableSeq || 0
    readonly property var pair: s.pair || ({})
    // Autoplay (suggestions after the queue ends) and favourite flag
    readonly property bool autoplay: s.autoplay === undefined ? true : !!s.autoplay
    // waiting for the network (spinner shows)
    readonly property bool buffering: !!s.buffering
    // writing a song to cache (cache.rs), shows ui/topbar/ActivityMark.qml
    readonly property bool caching: !!s.caching
    readonly property bool meter: !!s.meter   // digital level meter on Now Playing
    // false while meter or spectrum shows with the screen off
    readonly property bool lit: s.lit !== false
    // artwork place: "cover", "spectrum" or "meter"
    readonly property string display: s.display === "cover" || s.display === "spectrum" || s.display === "meter"
                                      ? s.display : (s.meter ? "meter" : "cover")
    readonly property bool favNow: !!s.favNow
    // playing song has lyrics: "yes", "no" or "" (unknown)
    readonly property string lyricsNow: s.lyricsNow === "yes" || s.lyricsNow === "no" ? s.lyricsNow : ""
    // Downloads (offline.rs)
    readonly property int offlineV: s.offlineV || 0
    readonly property int offlineN: s.offlineN || 0
    readonly property int offlineMb: s.offlineMb || 0
    readonly property var dl: s.dl || ({})
    // playing song: "done", "wait", "" or "-" (not YouTube's)
    readonly property string downloadNowState: s.dlNow === "done" || s.dlNow === "wait" || s.dlNow === "" ? s.dlNow : "-"
    property var offline: ({ done: {}, wait: {}, albums: {} })
    onOfflineVChanged: readOffline()
    property var offlineReader: null
    function readOffline() {
        if (!offlineReader) offlineReader = reader()
        var x = offlineReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var o
            try { o = JSON.parse(x.responseText) } catch (e) { return }
            var m = { done: {}, wait: {}, albums: {} }, k
            for (k = 0; k < (o.done || []).length; k++) m.done[o.done[k]] = true
            for (k = 0; k < (o.wait || []).length; k++) m.wait[o.wait[k]] = true
            for (k = 0; k < (o.albums || []).length; k++) m.albums[o.albums[k]] = true
            net.offline = m
        }
        x.open("GET", dir + "offline.json?r=" + Date.now())
        x.send()
    }
    // "done", "wait" (waiting or downloading) or ""
    function downloadState(v) { return !v ? "" : offline.done[v] ? "done" : offline.wait[v] ? "wait" : "" }
    function albumDownloaded(b) { return !!b && !!offline.albums[String(b).replace(/^offline:/, "")] }
    // marked here at once, netplayd's list follows
    function markOffline(vs, albumId) {
        var m = { done: offline.done, wait: {}, albums: {} }, k
        for (k in offline.wait) m.wait[k] = true
        for (k in offline.albums) m.albums[k] = true
        for (k = 0; k < vs.length; k++) if (vs[k] && !m.done[vs[k]]) m.wait[vs[k]] = true
        if (albumId) m.albums[albumId] = true
        offline = m
    }
    function unmarkOffline(id) {
        var m = { done: {}, wait: {}, albums: {} }, k
        for (k in offline.done) if (k !== id) m.done[k] = true
        for (k in offline.wait) if (k !== id) m.wait[k] = true
        for (k in offline.albums) if (k !== id) m.albums[k] = true
        offline = m
    }
    // Download a song, or an album or playlist (netplayd fetches its page)
    function rowDownload(pageId, section, item, it) {
        send("dl\n" + pageId + "\n" + section + "\n" + item)
        if (it && it.v) markOffline([it.v], "")
        else if (it && it.b) markOffline([], it.b)
    }
    // Download the open album or playlist page (songs: ids)
    function downloadPage(pageId, albumId, songs) { send("dl-page\n" + pageId); markOffline(songs || [], albumId) }
    function downloadNow() { send("dl-now"); patch({ dlNow: "wait" }, true) }
    function removeDownloadNow() { send("dl-now\nrm"); patch({ dlNow: "" }, true) }
    // Remove a song, album or playlist and its unshared songs
    function removeDownload(id) { send("dl-rm\n" + id); unmarkOffline(String(id).replace(/^offline:/, "")) }
    // shuffle: songs after the current one, repeat: 0 off, 1 song, 2 all
    readonly property bool shuffle: !!s.shuffle
    readonly property int repeatMode: s.repeat || 0
    property int sent: 0
    // Language for YouTube's text (hl), sent when it differs
    readonly property string youtubeLanguage: Tn.youtubeLanguage() + (typeof viewstyle !== "undefined" ? viewstyle.empty_string : "")
    property real languageTold: 0
    function tellLanguage() {
        if (!installed || (s.lang || "en") === youtubeLanguage || Date.now() - languageTold < 5000) return
        languageTold = Date.now()
        send("lang\n" + youtubeLanguage)
    }
    onSChanged: tellLanguage()
    onYoutubeLanguageChanged: tellLanguage()
    // local tap changes, kept until netplayd agrees (or 2 s)
    property var pending: null
    // last state.json text, same text is skipped
    property var lastText: ""

    function send(text) {
        lastText = ""
        var x = new XMLHttpRequest()
        x.open("PUT", dir + "cmd." + (sent % 8))
        sent++
        x.send(text + "\n")
        burst.left = 6
        burst.restart()
    }
    // Patch fields at once (the page answers a tap before netplayd)
    function patch(fields, keep) {
        var c = {}
        for (var k in s) c[k] = s[k]
        for (var f in fields) c[f] = fields[f]
        s = c
        lastText = ""
        if (keep) pending = { fields: fields, until: Date.now() + 2000 }
    }
    Timer {
        id: burst
        property int left: 0
        interval: 150
        repeat: true
        onTriggered: { net.poll(); if (--left <= 0) stop() }
    }
    // Qt 5.3 keeps every failed request, so reuse one per reader
    property var stateReader: null
    property int readers: 0
    function reader() { readers++; return new XMLHttpRequest() }
    function poll() {
        if (!stateReader) stateReader = reader()
        var x = stateReader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var text = x.responseText
            if (!text || text.charAt(0) !== "{") { net.installed = false; net.lastText = ""; return }
            try {
                // unchanged, but still tell the language if not taken
                if (text === net.lastText && !net.pending) { net.tellLanguage(); return }
                var o = JSON.parse(text)
                // If owner is USB DAC or Bluetooth receiver, then it's Sony's turn
                if (o.owner === "usbdac") { o.owner = "sony"; o.usbdac = true }
                else if (o.owner === "btrx") { o.owner = "sony"; o.btrx = true }
                var p = net.pending
                if (p) {
                    var same = true
                    for (var f in p.fields) if (o[f] !== p.fields[f]) same = false
                    if (same || Date.now() > p.until) net.pending = null
                    else for (var g in p.fields) o[g] = p.fields[g]
                }
                net.s = o
                net.installed = true
                net.lastText = text
            } catch (e) { }
        }
        x.open("GET", dir + "state.json?r=" + Date.now())
        x.send()
    }
    Timer { interval: net.interval; running: net.polling; repeat: true; triggeredOnStart: true; onTriggered: net.poll() }

    //////////////
    // Commands //
    //////////////
    function toggle() {
        if (st === "playing") patch({ st: "paused" }, true)
        // playing again, network player's turn at once
        else if (st === "paused") patch(owner !== "" ? { st: "playing", owner: "net" } : { st: "playing" }, true)
        send("toggle")
    }
    function pause() { send("pause") }
    function resume() { send("resume") }
    function next() { if (active) patch({ st: "loading", pos: 0 }, false); send("next") }
    function prev() { if (active) patch({ pos: 0 }, false); send("prev") }
    function stop() { send("stop") }
    function seek(secs) { send("seek\n" + Math.max(0, Math.round(secs))) }
    // Seek to a lyrics line (netplayd takes fractional seconds)
    function seekExact(secs) { send("seek\n" + Math.max(0, secs).toFixed(2)) }
    function yieldOutput() { send("yield") }
    // Sony's player started: yield if playing here, else send sony
    function sonyTookOver() {
        if (playing) yieldOutput()
        else if (owner === "net") send("sony")
        else return
        if (owner !== "") patch({ owner: "sony" }, true)
    }
    function setDlna(on) { send("dlna\n" + (on ? "on" : "off")); patch({ dlna: on }, false) }
    // Network changed (wifi.json via NetHome), netplayd retries what waited
    function netChange() { send("netchange") }
    function play(pageId, section, item) { send("play\n" + pageId + "\n" + section + "\n" + item) }
    function signIn() { send("signin") }
    // Row options, user's lists, Autoplay
    function rowFavorite(pageId, section, item) { send("fav\n" + pageId + "\n" + section + "\n" + item) }
    function rowQueue(pageId, section, item, next) { send("queue-add\n" + pageId + "\n" + section + "\n" + item + "\n" + (next ? "next" : "end")) }
    function toggleFavoriteNow() { send("fav-now"); patch({ favNow: !favNow }, false) }
    function forgetSearch(q) { send("search-forget\n" + q) }
    function clearSearches() { send("search-clear") }
    function setMeter(on) { patch({ meter: on }, true); send("meter\n" + (on ? "on" : "off")) }
    // Display mode (kept by netplayd)
    function setDisplay(d) { patch({ display: d, meter: d === "meter" }, true); send("display\n" + d) }
    function setSpectrum(on) { send("spectrum\n" + (on ? "on" : "off")) }
    function setAutoplay(on) { send("autoplay\n" + (on ? "on" : "off")); patch({ autoplay: on }, false) }
    function playQueued(i) { patch({ st: "loading", idx: i, pos: 0 }, false); send("playq\n" + i) }
    // Up next row options (KEY: video id or address)
    function editQueued(i, key, how) { send("queue-edit\n" + i + "\n" + key + "\n" + how) }
    function favQueued(i, key) { send("fav-q\n" + i + "\n" + key) }
    function moveQueued(i, key, to) { send("queue-edit\n" + i + "\n" + key + "\nmove\n" + to) }
    function setShuffle(on) { patch({ shuffle: on }, true); send("shuffle\n" + (on ? "on" : "off")) }
    // off -> all -> one -> off (like YouTube Music)
    function cycleRepeat() {
        var m = repeatMode === 0 ? 2 : repeatMode === 2 ? 1 : 0
        patch({ repeat: m }, true)
        send("repeat\n" + ["off", "one", "all"][m])
    }
    // Up next queue, cb({idx, items}) once queue.json is there
    property int queueAsked: 0
    function requestQueue(cb) {
        queueAsked++
        var asked = queueAsked
        var before = Date.now()
        send("queue")
        var tries = 0
        var x = reader()   // one for every try
        var done = false
        var poll = function () {
            x.onreadystatechange = function () {
                if (x.readyState !== XMLHttpRequest.DONE) return
                var q = null
                try { q = JSON.parse(x.responseText) } catch (e) { }
                if (asked !== net.queueAsked || done || !q || !q.items) return
                done = true
                queueTimer.stop()
                cb(q)
            }
            // Asked again even without an answer (a missing file never gives one)
            if (++tries < 15) queueTimer.later(poll)
            x.open("GET", dir + "queue.json?r=" + Date.now())
            x.send()
        }
        queueTimer.later(poll)
    }
    Timer {
        id: queueTimer
        interval: 250
        property var fn: null
        function later(f) { fn = f; restart() }
        onTriggered: if (fn) fn()
    }
    // Lyrics (lyrics.json on "lyrics ID"), one ask at a time
    property int lyricsSerial: 0
    property var lyricsWait: null   // {id, cb, until, x}
    function requestLyrics(cb) {
        lyricsSerial++
        var id = "l" + (Date.now() % 1000000) + "x" + lyricsSerial
        lyricsWait = { id: id, cb: cb, until: Date.now() + 60000, x: reader() }
        send("lyrics\n" + id)
        lyricsTimer.quick = 6
        lyricsTimer.restart()
        return id
    }
    function cancelLyrics() { lyricsWait = null }
    Timer {
        id: lyricsTimer
        // every 150 ms for the first second, then 400 ms
        property int quick: 0
        interval: quick > 0 ? 150 : 400
        repeat: true
        onTriggered: {
            if (quick > 0) quick--
            var w = net.lyricsWait
            if (!w) { stop(); return }
            if (Date.now() > w.until) {
                net.lyricsWait = null
                stop()
                w.cb({ id: w.id, st: "error" })
                return
            }
            var x = w.x
            x.onreadystatechange = function () {
                if (x.readyState !== XMLHttpRequest.DONE) return
                var l = null
                try { l = JSON.parse(x.responseText) } catch (e) { return }
                if (net.lyricsWait !== w || !l || l.id !== w.id || !l.st || l.st === "loading") return
                net.lyricsWait = null
                w.cb(l)
            }
            x.open("GET", net.dir + "lyrics.json?r=" + Date.now())
            x.send()
        }
    }
    function signInStop() { send("signin-stop") }
    function signOut() { send("signout"); patch({ signedIn: false, account: "", needPrepare: false, signInValid: false, signInRefused: false }, false) }

    /////////////////////////
    // YouTube Music Pages //
    /////////////////////////
    property int pageSerial: 0
    property var waiting: ({})   // id -> {cb, until}
    function requestPage(kind, arg, cb) {
        pageSerial++
        var id = "p" + (Date.now() % 1000000) + "x" + pageSerial
        awaitPage(id, cb)
        send("page\n" + id + "\n" + kind + "\n" + (arg || ""))
        return id
    }
    // Wait for a page's later version without asking
    function awaitPage(id, cb) {
        var w = waiting
        w[id] = { cb: cb, until: Date.now() + 30000 }
        waiting = w
        pageTimer.quick = 5
        pageTimer.restart()
    }
    function cancelPages() { waiting = ({}) }
    Timer {
        id: pageTimer
        // every 100 ms for half a second, then 400 ms
        property int quick: 0
        interval: quick > 0 ? 100 : 400
        repeat: true
        onTriggered: {
            if (quick > 0) quick--
            var any = false
            for (var id in net.waiting) {
                any = true
                net.fetchPage(id)
            }
            if (!any) stop()
        }
    }
    function fetchPage(id) {
        var w = waiting[id]
        if (!w) return
        if (!w.x) w.x = reader()   // one for every try
        if (Date.now() > w.until) {   // 30 s
            delete waiting[id]
            w.cb({ id: id, error: "The network did not answer." })
            return
        }
        var x = w.x
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            if (!x.responseText || x.responseText.charAt(0) !== "{") return
            var page
            try { page = JSON.parse(x.responseText) } catch (e) { return }
            var w2 = net.waiting[id]
            if (!w2) return
            delete net.waiting[id]
            w2.cb(page)
        }
        x.open("GET", dir + "page-" + id + ".json?r=" + Date.now())
        x.send()
    }

    function clock(secs) {
        var t = Math.max(0, Math.floor(secs))
        var m = Math.floor(t / 60), s2 = t % 60
        var h = Math.floor(m / 60)
        if (h > 0) return h + ":" + (m % 60 < 10 ? "0" : "") + (m % 60) + ":" + (s2 < 10 ? "0" : "") + s2
        return m + ":" + (s2 < 10 ? "0" : "") + s2
    }
}
