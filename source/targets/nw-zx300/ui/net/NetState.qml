import QtQuick 2.3
import "NetText.js" as Tn

// NW-ZX300 port r16: the network player's state, from netplayd (/tmp/patchman-net, see
// netplay-zx300/src/serve.rs). Reads state.json; sends one command per file (cmd.0 … cmd.7);
// asks for YouTube Music pages and calls back when page-<id>.json arrives. Qt 5.3, ES5.
Item {
    id: net
    visible: false
    property string dir: "file:///tmp/patchman-net/"
    // r33: twice a second while something is active, and a few quick reads after each command
    property int interval: active ? 500 : 1000
    // r41: read only while `polling` (the top bar's copies: while their header shows); a reader
    // turned on again reads at once (the Timer's triggeredOnStart)
    property bool polling: true
    property var s: ({})
    property bool installed: false
    readonly property string st: s.st || "stopped"
    readonly property bool active: st === "playing" || st === "loading" || st === "paused"
    readonly property bool playing: st === "playing" || st === "loading"
    readonly property string src: s.src || ""
    // r41: whose player played last, netplayd's `owner` in state.json: "sony" from when Sony's player
    // takes over (its yield, the side buttons going back to Sony), "net" from when the network player
    // starts playing; a pause changes neither, so a track paused here is not the network player's
    // turn once Sony's has played. "" from an older netplayd without the field (NetHome then guesses
    // as before r41). netplayd's "usbdac" (Sony's USB DAC mode has the output, the network player
    // paused) and "btrx" (Sony's Bluetooth receiver, the same way) read as "sony" here and in `s` (see
    // poll), so every reader, the top bar's RightCluster included, gives Sony's player the turn;
    // usbDac and btReceiver tell them apart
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
    // r26: "sony" when the sound goes through Sony's sound service (its effects apply)
    readonly property string outPath: s.out || ""
    readonly property bool hiRes: !!s.hires
    readonly property int want: s.want || 0
    readonly property int queueIndex: s.idx || 0
    readonly property int queueLength: s.qlen || 0
    readonly property int queueVersion: s.qv || 0   // r39: a song moved, a favourite changed
    readonly property bool dlnaOn: s.dlna === undefined ? true : !!s.dlna
    readonly property string dlnaName: s.dlnaName || "Walkman NW-ZX300"
    readonly property bool online: !!s.net
    // r43: netplayd's count of the network changes it handled (another network, address or gateway,
    // or the network back after a long outage: netplay-zx300/src/net.rs), and its run (another one
    // after netplayd started again: the pages it had are gone). NetHome reads the page again on them.
    readonly property int netEpoch: s.netEpoch || 0
    readonly property string run: s.run || ""
    // r19: YouTube sign-in (netplay-zx300/src/pair.rs): signed in, as whom, whether YouTube's
    // current player still needs preparing, and the sign-in page's {active, url, code, step, status}
    readonly property bool signedIn: !!s.signedIn
    readonly property string account: s.account || ""
    readonly property bool needPrepare: !!s.needPrepare
    // r45: the sign-in works (YouTube confirmed the account and has not refused it since): the
    // sign-in page is not opened then unless YouTube's player needs preparing (SignInView)
    readonly property bool signInValid: !!s.signInValid
    readonly property bool signInRefused: !!s.signInRefused
    // r45: the format of the last song netplayd could not play because of its format, and a count
    // that goes up with each (NetHome opens Sony's dialog once for each)
    readonly property string unplayable: s.unplayable || ""
    readonly property int unplayableSeq: s.unplayableSeq || 0
    readonly property var pair: s.pair || ({})
    // r24: Autoplay (suggestions after a queue ends) and whether the current track is a favourite
    readonly property bool autoplay: s.autoplay === undefined ? true : !!s.autoplay
    // r42: playback waiting for the network (the spinner shows)
    readonly property bool buffering: !!s.buffering
    // r42: netplayd writing a song to keep (cache.rs: the one playing as it downloads, or one fetched
    // ahead): the status bar's activity mark shows (ui/topbar/ActivityMark.qml)
    readonly property bool caching: !!s.caching
    readonly property bool meter: !!s.meter   // r39: the digital level meter on Now Playing
    // r49: false while the meter or the spectrum is shown and the screen is off: netplayd measures
    // neither then, and Now Playing stops reading and drawing them (an older netplayd: always lit)
    readonly property bool lit: s.lit !== false
    // r41: what Now Playing shows in the artwork's place (Options ▸ Change Playback Screen): "cover",
    // "spectrum" (the spectrum analyzer) or "meter" (the digital level meter); an older netplayd has
    // only meter
    readonly property string display: s.display === "cover" || s.display === "spectrum" || s.display === "meter"
                                      ? s.display : (s.meter ? "meter" : "cover")
    readonly property bool favNow: !!s.favNow
    // r45 (owner: Lyrics disabled for a song without lyrics): whether the song playing has lyrics,
    // as netplayd knows it once the song plays: "yes", "no" or "" (not known)
    readonly property string lyricsNow: s.lyricsNow === "yes" || s.lyricsNow === "no" ? s.lyricsNow : ""
    // r46 (owner: "add an option to download music for offline listening"; "Download can be whole
    // album download or single song download"): netplayd's downloads (offline.rs), kept on the
    // Walkman's storage: how many songs and MB, what downloads now (dl: { v, got, len, n waiting,
    // wait: why nothing downloads }), and the list's version: offline.json (the songs downloaded,
    // waiting, and the albums and playlists downloaded whole) is read again when it changes
    readonly property int offlineV: s.offlineV || 0
    readonly property int offlineN: s.offlineN || 0
    readonly property int offlineMb: s.offlineMb || 0
    readonly property var dl: s.dl || ({})
    // the song playing: "done", "wait", "" or (not YouTube's) "-"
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
    // (marked here at once; netplayd's list follows)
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
    // a row's song on its own, or an album's or playlist's songs as that album (netplayd fetches its page)
    function rowDownload(pageId, section, item, it) {
        send("dl\n" + pageId + "\n" + section + "\n" + item)
        if (it && it.v) markOffline([it.v], "")
        else if (it && it.b) markOffline([], it.b)
    }
    // the album or playlist page open (`songs`: its songs' ids)
    function downloadPage(pageId, albumId, songs) { send("dl-page\n" + pageId); markOffline(songs || [], albumId) }
    function downloadNow() { send("dl-now"); patch({ dlNow: "wait" }, true) }
    function removeDownloadNow() { send("dl-now\nrm"); patch({ dlNow: "" }, true) }
    // a song, or an album or playlist (its id, or "offline:<id>"), with its songs kept for no other
    function removeDownload(id) { send("dl-rm\n" + id); unmarkOffline(String(id).replace(/^offline:/, "")) }
    // r33: shuffle (the songs after the current one) and repeat (0 off, 1 the song, 2 all)
    readonly property bool shuffle: !!s.shuffle
    readonly property int repeatMode: s.repeat || 0
    property int sent: 0
    // r36: YouTube's own text (its section titles, its error reasons) in Sony's language: netplayd
    // passes this on as YouTube's hl. Told when it differs from what netplayd reports ("lang",
    // English until told), so a restarted netplayd is told again.
    readonly property string youtubeLanguage: Tn.youtubeLanguage() + (typeof viewstyle !== "undefined" ? viewstyle.empty_string : "")
    property real languageTold: 0
    function tellLanguage() {
        if (!installed || (s.lang || "en") === youtubeLanguage || Date.now() - languageTold < 5000) return
        languageTold = Date.now()
        send("lang\n" + youtubeLanguage)
    }
    onSChanged: tellLanguage()
    onYoutubeLanguageChanged: tellLanguage()
    // r33: what the page changed itself on a tap, kept over netplayd's state until netplayd says
    // the same (or 2 s pass), so an older reading cannot flip it back
    property var pending: null
    // r41: state.json as last published: the same text is not published again (each `s` re-ran about
    // 30 bindings here; netplayd rewrites the file only when it changes). Cleared by every local
    // change, so the next reading always replaces it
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
    // the state with some fields changed at once (the page answers the tap before netplayd does)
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
    // r42: one request object for every read of state.json (and one per page or queue asked for),
    // opened again for each read: Qt 5.3 keeps every XMLHttpRequest whose read fails (a file not
    // there yet) for good (its error path never lets go of the object), and a new one each poll
    // made those add up. `readers`: request objects made (tests)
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
                // (unchanged: netplayd is still told the language if it did not take it)
                if (text === net.lastText && !net.pending) { net.tellLanguage(); return }
                var o = JSON.parse(text)
                // r41: Sony's USB DAC mode or Bluetooth receiver as the owner: Sony's turn for every
                // reader (see owner)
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

    // ---- commands ---------------------------------------------------------------------------
    function toggle() {
        if (st === "playing") patch({ st: "paused" }, true)
        // (r41: playing again, the network player's turn at once, as netplayd will say)
        else if (st === "paused") patch(owner !== "" ? { st: "playing", owner: "net" } : { st: "playing" }, true)
        send("toggle")
    }
    function pause() { send("pause") }
    function resume() { send("resume") }
    function next() { if (active) patch({ st: "loading", pos: 0 }, false); send("next") }
    function prev() { if (active) patch({ pos: 0 }, false); send("prev") }
    function stop() { send("stop") }
    function seek(secs) { send("seek\n" + Math.max(0, Math.round(secs))) }
    // r45 (owner: "Try to implement time-synced lyrics"): to a lyrics line's start, to the hundredth
    // of a second (netplayd takes seconds with a fraction; seek rounds them for the seek bar)
    function seekExact(secs) { send("seek\n" + Math.max(0, secs).toFixed(2)) }
    function yieldOutput() { send("yield") }
    // r41: Sony's player started. Playing here: the output let go ("yield", as before), which makes
    // it Sony's turn too. Paused here (past the hook's 1.5 s hold) nothing told netplayd, and `owner`
    // stayed "net": "sony" says it is Sony's turn without stopping anything (a paused song stays
    // paused). Not when netplayd already says "sony", nor to an older netplayd (no `owner`), which
    // has no such command. The UI follows at once (held until netplayd says the same, or 2 s).
    function sonyTookOver() {
        if (playing) yieldOutput()
        else if (owner === "net") send("sony")
        else return
        if (owner !== "") patch({ owner: "sony" }, true)
    }
    function setDlna(on) { send("dlna\n" + (on ? "on" : "off")); patch({ dlna: on }, false) }
    // r43: the network changed as wifi.json says (NetHome): netplayd ends what waits on the old
    // network and asks again (nothing if it has just done so itself)
    function netChange() { send("netchange") }
    function play(pageId, section, item) { send("play\n" + pageId + "\n" + section + "\n" + item) }
    function signIn() { send("signin") }
    // r24: a row's options, the owner's lists, Autoplay
    function rowFavorite(pageId, section, item) { send("fav\n" + pageId + "\n" + section + "\n" + item) }
    function rowQueue(pageId, section, item, next) { send("queue-add\n" + pageId + "\n" + section + "\n" + item + "\n" + (next ? "next" : "end")) }
    function toggleFavoriteNow() { send("fav-now"); patch({ favNow: !favNow }, false) }
    function forgetSearch(q) { send("search-forget\n" + q) }
    function clearSearches() { send("search-clear") }
    function setMeter(on) { patch({ meter: on }, true); send("meter\n" + (on ? "on" : "off")) }
    // r41: the display (kept by netplayd), and whether the spectrum analyzer is shown while something
    // plays (netplayd measures for it only then)
    function setDisplay(d) { patch({ display: d, meter: d === "meter" }, true); send("display\n" + d) }
    function setSpectrum(on) { send("spectrum\n" + (on ? "on" : "off")) }
    function setAutoplay(on) { send("autoplay\n" + (on ? "on" : "off")); patch({ autoplay: on }, false) }
    function playQueued(i) { patch({ st: "loading", idx: i, pos: 0 }, false); send("playq\n" + i) }
    // r39: Up next's row options (KEY: the song's video id or address, in case the queue moved on)
    function editQueued(i, key, how) { send("queue-edit\n" + i + "\n" + key + "\n" + how) }
    function favQueued(i, key) { send("fav-q\n" + i + "\n" + key) }
    function moveQueued(i, key, to) { send("queue-edit\n" + i + "\n" + key + "\nmove\n" + to) }
    function setShuffle(on) { patch({ shuffle: on }, true); send("shuffle\n" + (on ? "on" : "off")) }
    // off → all → one → off, as in YouTube Music
    function cycleRepeat() {
        var m = repeatMode === 0 ? 2 : repeatMode === 2 ? 1 : 0
        patch({ repeat: m }, true)
        send("repeat\n" + ["off", "one", "all"][m])
    }
    // The queue (Up next): netplayd writes queue.json on "queue"; cb({idx, items}) once it is there.
    property int queueAsked: 0
    function requestQueue(cb) {
        queueAsked++
        var asked = queueAsked
        var before = Date.now()
        send("queue")
        var tries = 0
        var x = reader()   // (r42: one for every try)
        var poll = function () {
            x.onreadystatechange = function () {
                if (x.readyState !== XMLHttpRequest.DONE) return
                var q = null
                try { q = JSON.parse(x.responseText) } catch (e) { }
                if (asked !== net.queueAsked) return
                if (q && q.items) { cb(q); return }
                if (++tries < 15) queueTimer.later(poll)
            }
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
    // r45 (owner: Now Playing's Lyrics): the playing song's lyrics. netplayd writes lyrics.json on
    // "lyrics ID" ("loading" at once, or what it kept for the song; then YouTube Music's answer);
    // cb({ st: "ok", text, source[, lines: [[ms, "words"], …] when timed] } | { st: "none" } |
    // { st: "error" }) once the answer to this ask
    // is there, or { st: "error" } after 60 s (YouTube is asked twice, 45 s at most each). One ask at
    // a time (a newer one replaces it), with one request object read again on each try (r42: the
    // file may not be there yet). cancelLyrics: no answer wanted (the view closed); netplayd still
    // keeps what comes for the next opening.
    property int lyricsSerial: 0
    property var lyricsWait: null   // { id, cb, until, x }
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
        // the first second every 150 ms (a kept answer is there at once), then every 400 ms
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

    // ---- YouTube Music pages ----------------------------------------------------------------
    property int pageSerial: 0
    property var waiting: ({})   // id -> {cb, until}
    function requestPage(kind, arg, cb) {
        pageSerial++
        var id = "p" + (Date.now() % 1000000) + "x" + pageSerial
        awaitPage(id, cb)
        send("page\n" + id + "\n" + kind + "\n" + (arg || ""))
        return id
    }
    // r42: cb(page) once page-<id>.json is there (or an error after 30 s), without asking netplayd
    // for it: a page's later version (its `follow`, MusicPanel.arrived)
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
        // r42: the first half second every 100 ms (netplayd answers Home from its cache, and its own
        // lists, at once: the page waited 400 ms for them), then every 400 ms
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
        if (!w.x) w.x = reader()   // (r42: one for every try)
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
