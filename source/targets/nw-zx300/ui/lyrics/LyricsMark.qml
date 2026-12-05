import QtQuick 2.3

// NW-ZX300 port r50 (owner, 2026-12-06: "can you show the lyrics icon when timed lyrics is available
// just like how original Sony does when lyrics available?"): whether the song on one of Sony's player
// screens has timed lyrics beside its file. Sony shows its lyrics mark (in its metadata area,
// PlayerMetaDataArea, 0x6315a1) when its library links a lyrics file to the song (lyrics_status 2),
// which it does only as it takes a song in: an LRC saved later (Look up lyrics, or copied in by
// itself) never gets it. Each player screen's metadata area loads this for its screen: while the
// screen is on display (is_activated), for each song it shows (entry_id), netplayd is asked (lrc.8 or
// lrc.9: "lyricsmark ID ENTRY"; netplay-zx300/src/serve.rs lyrics_mark: the song's file from Sony's
// library, an LRC beside it with times) and its answer read (lyricsmark.json); `timed` says it. Songs
// seen keep their answer (shown at once when they come back, asked again meanwhile); all are asked
// again after Look up lyrics has saved a song's lyrics (PowerMenu's lyricsSaved).
// A tap on the mark opens Display Lyrics (owner, 2026-12-06: "clicking that lyrics icon also open lyrics
// screen"), as its row in the player's options does: the options menu hands the row's index to the
// window's navigation bar (0x5ef44c: DialogWrapper onSelected: option(item_id)), whose option(int)
// signal Sony's player acts on; the mark finds the player window's bar and its options
// (optionMenuModel: Sony's rows, the one whose icon is ic_option_show_lyrics) and sends that signal
// itself, so no menu opens.
Item {
    id: mark
    objectName: "patchmanLyricsMark"
    property var screen: null                    // Sony's player screen (entry_id, is_activated)
    property Item icon: null                     // Sony's mark (lyricsImage): a tap opens Display Lyrics
    property var playerWindow: typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassettePlayerWindow : null
    property string dir: "file:///tmp/patchman-net/"
    readonly property bool active: !!screen && !!screen.is_activated
    readonly property string entry: screen && screen.entry_id !== undefined && screen.entry_id !== null
                                    && Number(screen.entry_id) > 0 ? String(Math.round(Number(screen.entry_id))) : ""
    readonly property int saves: typeof pmPower !== "undefined" && pmPower && pmPower.item
                                 && pmPower.item.lyricsSaved !== undefined ? pmPower.item.lyricsSaved : 0
    property bool timed: false
    property var known: ({})                     // entry -> timed, as answered
    property string askId: ""
    property string askedFor: ""
    property int sent: 0
    property int tries: 0

    onEntryChanged: update()
    onActiveChanged: update()
    // (the song shown keeps its mark meanwhile)
    onSavesChanged: { known = ({}); if (active && entry !== "") ask() }
    Component.onCompleted: update()

    function update() {
        timed = entry !== "" && known[entry] === true
        if (active && entry !== "") ask()
    }
    function ask() {
        sent++
        askId = "m" + Date.now().toString(36) + sent
        askedFor = entry
        var x = new XMLHttpRequest()
        x.open("PUT", dir + "lrc." + (8 + sent % 2))
        x.send(["lyricsmark", askId, entry].join("\n") + "\n")
        tries = 0
        poll.restart()
    }
    // one request object for every read (Qt 5.3 keeps each one whose read fails)
    property var reader: null
    function read() {
        if (!reader) reader = new XMLHttpRequest()
        var x = reader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !poll.running) return
            var a = null
            try { a = JSON.parse(x.responseText || "") } catch (e) { a = null }
            if (!a || a.id !== mark.askId) return
            poll.stop()
            var k = mark.known
            k[mark.askedFor] = a.timed === true
            mark.known = k
            if (mark.askedFor === mark.entry) mark.timed = a.timed === true
        }
        x.open("GET", dir + "lyricsmark.json")
        x.send()
    }
    // the tap: on the mark, a little larger than it (it is 40 px); dimmed while pressed
    MouseArea {
        parent: mark.icon ? mark.icon : mark
        anchors.fill: parent
        anchors.margins: -14
        enabled: !!mark.icon
        onPressedChanged: if (mark.icon) mark.icon.opacity = pressed ? 0.5 : 1
        onClicked: if (!opened.running) { opened.start(); mark.openLyrics() }
    }
    Timer { id: opened; interval: 1500 }         // (one open per tap: Sony's screen moves on meanwhile)
    function findIn(root, test) {
        var pending = [root], seen = 0
        while (pending.length && seen++ < 2048) {
            var it = pending.shift()
            if (!it) continue
            if (test(it)) return it
            var c = it.children || []
            for (var i = 0; i < c.length; i++) pending.push(c[i])
        }
        return null
    }
    function openLyrics() {
        var bar = playerWindow ? findIn(playerWindow, function (it) {
            return typeof it.option === "function" && !!it.optionMenuModel && typeof it.optionMenuModel.coverIcon === "function"
        }) : null
        var m = bar ? bar.optionMenuModel : null
        var n = m && typeof m.count === "function" ? m.count() : 0
        for (var i = 0; i < n; i++) {
            if ((typeof m.level !== "function" || m.level(i) === 1) && /show_lyrics/.test(String(m.coverIcon(i)))) {
                console.log("patchman: lyrics mark: opens Display Lyrics (options row " + m.listIndex(i) + ")")
                bar.option(m.listIndex(i))
                return true
            }
        }
        console.log("patchman: lyrics mark: no Display Lyrics in the player's options (" + (bar ? n + " rows" : "no navigation bar") + ")")
        return false
    }
    Timer {
        id: poll
        interval: 120
        repeat: true
        onTriggered: {
            if (++mark.tries > 25) { stop(); return }   // (3 s: no answer, no mark)
            mark.read()
        }
    }
}
