import QtQuick 2.3
import "qrc:/parts"
import "../i18n/PatchmanText.js" as PmText

// NW-ZX300 port r50 (owner, 2026-12-05: "port netplay's timed lyrics and animation to Sony's Player
// and add a button in Settings popup to lookup timed-lyrics for Sony's song and download"): Look up
// lyrics, the row after Display Lyrics in the options of Sony's player (0x60eaae). The song Sony's
// player screen shows (its meta_data: title, artist, album; its total_playback_time; its entry_id, the
// song's id in Sony's music library) goes to netplayd (lrc.N: "sonylyrics"), which finds the song's
// file in the library (netplay-zx300/src/mtpdb.rs) and the song on YouTube Music, and saves its timed
// lyrics beside the file as an LRC file (netplay-zx300/src/sonylrc.rs), where Sony's player reads a
// song's lyrics
// (Display Lyrics, drawn by ui/lyrics/SyncLyrics.qml). Its answer (sonylyrics.json) shows in a box
// drawn as Sony's popups are, in the middle of the screen: "Looking up lyrics…" while it is on its
// way, then what came of it for 4.5 s (a tap closes it sooner; the screen under it still works).
// PowerMenu.qml loads it once, over every screen; the main window (0x611889) names that Loader
// pmPower, and the option menu calls pmPower.item.lookUpLyrics().
Item {
    id: look
    objectName: "patchmanLyricsLookup"
    anchors.fill: parent
    property string dir: "file:///tmp/patchman-net/"
    // the player screen with the song, as the cassette screen finds it (tests set it)
    property var source: typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassetteMetadataSource : null
    property int sent: 0
    property string askId: ""
    property bool busy: false
    property double askedAt: 0
    property int timeout: 60000
    property string message: ""
    // songs' lyrics saved so far (the lyrics mark of Sony's player screens asks again: LyricsMark.qml)
    property int saved: 0
    visible: message !== ""

    // the song: title (none: nothing to look up), artist, album, length in ms, library id (0: none)
    function song() {
        var m = source && source.meta_data ? source.meta_data : null
        var title = m ? String(m.play_title || "").trim() : ""
        if (!title) return null
        var entry = Math.round(Number(source.entry_id) || 0)
        return { title: title, artist: String(m.artist_name || "").trim(), album: String(m.album_name || "").trim(),
                 length: Math.max(0, Math.round(Number(source.total_playback_time) || 0)), entry: entry > 0 ? entry : 0 }
    }
    function oneLine(s) { return String(s).replace(/[\r\n]+/g, " ") }
    function lookUp() {
        if (busy) { show(PmText.t("Looking up lyrics…"), false); return }
        var s = song()
        if (!s) { show(PmText.t("No song is playing."), true); return }
        askId = "s" + Date.now().toString(36) + (sent % 8)
        var x = new XMLHttpRequest()
        x.open("PUT", dir + "lrc." + (sent % 8))
        sent++
        x.send(["sonylyrics", askId, oneLine(s.title), oneLine(s.artist), oneLine(s.album), s.length, s.entry].join("\n") + "\n")
        busy = true
        askedAt = Date.now()
        show(PmText.t("Looking up lyrics…"), false)
        poll.restart()
    }
    // what netplayd's answer says
    function answerText(a) {
        switch (a.st) {
        case "saved": return PmText.t("Timed lyrics saved (%1 lines). Display Lyrics shows them.", a.lines || 0)
        case "untimed": return PmText.t("YouTube Music has this song's lyrics only without timing. Nothing was saved.")
        case "none": return PmText.t("YouTube Music has no lyrics for this song.")
        case "nomatch": return PmText.t("This song was not found on YouTube Music.")
        case "exists": return PmText.t("This song already has a lyrics file. It was kept as it is.")
        case "nofile": return PmText.t("This song's file was not found in the music library.")
        case "offline": return PmText.t("Connect to Wi-Fi to look up lyrics.")
        case "error": return a.msg === "write" ? PmText.t("The lyrics file could not be saved.")
                                               : PmText.t("YouTube Music did not answer. Try again later.")
        }
        return PmText.t("YouTube Music did not answer. Try again later.")
    }
    // one request object for every read (Qt 5.3 keeps each one whose read fails)
    property var reader: null
    function read() {
        if (!reader) reader = new XMLHttpRequest()
        var x = reader
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || !look.busy) return
            var a = null
            try { a = JSON.parse(x.responseText || "") } catch (e) { a = null }
            if (a && a.id === look.askId && a.st && a.st !== "looking") {
                look.busy = false
                poll.stop()
                if (a.st === "saved") look.saved++
                look.show(look.answerText(a), true)
            }
        }
        x.open("GET", dir + "sonylyrics.json")
        x.send()
    }
    Timer {
        id: poll
        interval: 400
        repeat: true
        onTriggered: {
            if (Date.now() - look.askedAt > look.timeout) {
                look.busy = false
                stop()
                look.show(PmText.t("No answer. Try again."), true)
                return
            }
            look.read()
        }
    }
    function show(text, thenHide) {
        message = text
        if (thenHide) hide.restart(); else hide.stop()
    }
    Timer { id: hide; interval: 4500; onTriggered: look.message = "" }

    // the box: Sony's popup frame (as PowerMenu.qml draws Sony's dialog), its text in the middle
    Item {
        id: box
        objectName: "patchmanLyricsLookupBox"
        width: 440
        height: Math.max(120, label.height + 60)
        x: Math.round((look.width - width) / 2)
        y: Math.round((look.height - height) / 2)
        BorderImage {
            anchors.fill: parent
            source: "qrc:/assets/images/popup_area_center_4r.png"
            border { left: 4; top: 4; right: 4; bottom: 4 }
            horizontalTileMode: BorderImage.Repeat
        }
        SCmnLabel {
            id: label
            objectName: "patchmanLyricsLookupText"
            x: 30
            width: parent.width - 60
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: look.message
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.M
        }
        // a tap closes it (the lookup goes on; its answer shows when it comes)
        MouseArea { anchors.fill: parent; onClicked: { hide.stop(); look.message = "" } }
    }
}
