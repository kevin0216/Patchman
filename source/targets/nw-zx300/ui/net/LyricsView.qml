import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NetText.js" as Tn
import "../common"

// NW-ZX300 port r45 (owner: "adding lyrics function for YouTube Music player UI (add Lyrics button
// between add to favorite and Up Next)"): the playing song's lyrics, YouTube Music's own (its
// Lyrics tab: the words, and the line saying where they come from, "Source: Musixmatch", in
// YouTube's language), asked of netplayd only when this opens (NetState.requestLyrics; netplayd
// keeps the last song's, so opening it again asks YouTube nothing). Slides in over Now Playing from
// the left as Up next does (QueueView.qml); Back or a swipe to the left takes it away. A song change
// while it is open asks again. The words as Sony's player shows a song's lyrics (its lyrics view):
// one text, centred, in Sony's middle size and first colour, on fixed lines; the source under them
// in Sony's small size and second colour; Sony's scroll indicator and edge glow. Loading, no lyrics,
// or no answer (with Try again) in the middle, in Sony's second colour. Plain text only, one text
// item for the words, no images.
// r45 (owner: "Try to implement time-synced lyrics"): when YouTube has the song's lines timed
// (netplayd's "lines", [[start ms, "words"], …]: yt.rs lyrics_timed), each line is a text of its own:
// the line being sung in Sony's first colour (white), the others in its third (its second, the
// grey of the song's name, was too close to white to tell the line at a glance), and the words
// scroll by themselves (400 ms) to keep it a little above the middle. The play position is
// netplayd's (state.json, a reading about every second) run on with the clock while playing; the
// line is found by halving (no loop over the lines), and the next change is timed for the next
// line's start, so nothing runs between lines. A finger moving the words stops the following for
// 4 s after they stop. A tap on a line plays the song from its start. Without timing, as before.
Rectangle {
    id: view
    objectName: "patchmanNetLyrics"
    property var net: null
    property bool open: false
    // netplayd's answer, { st: "ok", text, source }, { st: "none" } or { st: "error" }; null while
    // it loads
    property var answer: null
    readonly property bool loading: answer === null
    readonly property bool found: !!answer && answer.st === "ok" && !!answer.text
    readonly property bool failed: !!answer && answer.st === "error"
    // r45 (timed): the timed lines, when the answer has them; the line being sung (-1 before the
    // first)
    readonly property var lines: found && answer.lines && answer.lines.length > 0 ? answer.lines : null
    readonly property bool timed: lines !== null
    property int current: -1
    property real dragX: 0           // a swipe on it to the left, while the finger is down
    property bool tracking: false
    color: viewstyle.bgcolor.D1
    x: open ? Math.min(0, dragX) : -width
    visible: x > -width
    Behavior on x { enabled: !view.tracking && view.animate; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    // placed at once when it gets its width (as Up next: made at width 0, it slid across as the page
    // opened)
    property bool animate: false
    onWidthChanged: if (width > 0 && !animate) settleView.start()
    Timer { id: settleView; interval: 1; onTriggered: view.animate = true }
    SwipeArea {
        anchors.fill: parent
        onSwipingChanged: view.tracking = swiping
        onDxChanged: view.dragX = swiping ? dx : 0
        onSwiped: if (direction < 0) view.open = false
    }

    // the song playing (its place in the queue, title and artist), and the one the answer is for
    readonly property string songKey: net ? net.queueIndex + "/" + net.title + "/" + net.artist : ""
    property string answerKey: ""
    function refresh() {
        if (!net) return
        answer = null
        var key = songKey
        net.requestLyrics(function (l) {
            view.answer = l
            view.answerKey = key
            flick.contentY = 0
        })
    }
    // the network changed (Now Playing's refreshLists): asked again if YouTube had not answered
    function retry() { if (open && failed) refresh() }
    // opened again on the same song: its answer as it was, nothing asked
    onOpenChanged: {
        if (open) { if (!answer || failed || answerKey !== songKey) refresh(); else if (timed) { rebase(); place.restart() } }
        else if (net) net.cancelLyrics()
    }
    onSongKeyChanged: if (open) refresh()

    // ---- r45 (timed): following the song ------------------------------------------------------
    // The position in ms: netplayd's reading when it came (`basePos` at `baseAt`), run on with the
    // clock while playing (`ticking`). A reading is on average a few tenths of a second old when the
    // page sees it (netplayd publishes the position every 0.25 s and writes state.json at most every
    // 0.9 s; the page reads it every 0.5 s), so `lead` is added while playing (not yet measured
    // against the Walkman's sound).
    readonly property int lead: 200
    readonly property bool running: open && timed && !!net && net.st === "playing" && !net.buffering
    readonly property real reported: net ? net.pos : 0
    property real basePos: 0
    property real baseAt: 0
    property bool ticking: false
    property bool back: false        // the next line found may be an earlier one (a seek, a new answer)
    property var seekHold: null      // a tap's seek on its way: { until }
    property bool held: false        // a finger moved the words: not followed until 4 s after
    function posNow() { return ticking ? basePos + (Date.now() - baseAt) : basePos }
    // a reading (or playing, pausing, opening): the position from it
    function rebase() {
        if (!open || !timed) { ticking = false; follow.stop(); return }
        var guess = posNow()
        var p = running ? reported * 1000 + lead : ticking ? guess : reported * 1000
        // a tap's seek not reached yet: the readings from before it are not taken
        if (seekHold && Date.now() < seekHold.until && Math.abs(p - guess) > 1500) return
        seekHold = null
        if (Math.abs(p - guess) > 1500) back = true
        basePos = p
        baseAt = Date.now()
        ticking = running
        update()
    }
    onReportedChanged: rebase()
    onRunningChanged: rebase()
    // the line at the position (halving), and a wake-up at the next line's start
    function update() {
        if (!timed) { current = -1; follow.stop(); return }
        var p = posNow(), n = lines.length, lo = 0, hi = n - 1, i = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1
            if (lines[mid][0] <= p) { i = mid; lo = mid + 1 } else hi = mid - 1
        }
        // a reading a little behind the clock does not take the line back
        if (!back && i === current - 1 && lines[current][0] - p < 400) i = current
        back = false
        current = i
        if (ticking && i + 1 < n) { follow.interval = Math.max(20, Math.ceil(lines[i + 1][0] - p) + 5); follow.restart() }
        else follow.stop()
    }
    Timer { id: follow; onTriggered: view.update() }
    onCurrentChanged: if (!held) scrollToCurrent(false)
    // a new answer: no line yet, followed again, and placed at once on its line (again when the
    // lines are laid out: Sony's Column places them before the next frame)
    onLinesChanged: { current = -1; back = true; held = false; hold.stop(); rebase(); if (timed) place.restart() }
    Timer { id: place; interval: 50; onTriggered: view.scrollToCurrent(true) }
    // the line being sung a little above the middle (at once, or in 400 ms)
    function scrollToCurrent(now) {
        if (!timed || held || flick.dragging || flick.flicking) return
        var it = current >= 0 ? lineRepeater.itemAt(current) : null
        var y = it ? lineColumn.y + it.y + it.height / 2 - flick.height * 0.4 : 0
        y = Math.max(0, Math.min(y, flick.contentHeight - flick.height))
        scroll.stop()
        if (now) { flick.contentY = y; return }
        if (Math.abs(y - flick.contentY) < 1) return
        scroll.to = y
        scroll.start()
    }
    NumberAnimation { id: scroll; target: flick; property: "contentY"; duration: 400; easing.type: Easing.InOutQuad }
    Timer { id: hold; interval: 4000; onTriggered: { view.held = false; view.scrollToCurrent(false) } }
    // a tap on a line (content y): the song from that line's start
    function tapAt(y) {
        if (!timed || !net || net.src !== "yt" || !net.active || answerKey !== songKey) return
        var cy = y - lineColumn.y
        if (cy < 0 || cy >= lineColumn.height) return
        var lo = 0, hi = lines.length - 1, i = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1, it = lineRepeater.itemAt(mid)
            if (it && it.y <= cy) { i = mid; lo = mid + 1 } else hi = mid - 1
        }
        if (i < 0) return
        net.seekExact(lines[i][0] / 1000)
        seekHold = { until: Date.now() + 3000 }
        basePos = lines[i][0]
        baseAt = Date.now()
        back = true
        held = false
        hold.stop()
        update()
        scrollToCurrent(false)
    }

    ScreenTitleArea {
        id: title
        objectName: "patchmanNetLyricsTitle"
        visibleMusicLibraryTopicon: false
        height: 86
        titleText: Tn.t("Lyrics") + viewstyle.empty_string
        fontWeight: Font.Light
    }
    Flickable {
        id: flick
        objectName: "patchmanNetLyricsList"
        anchors.top: title.bottom
        anchors.bottom: parent.bottom
        width: 480
        visible: view.found
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        // r45 (timed): a finger moving the words: not followed until 4 s after they stop
        onMovementStarted: { scroll.stop(); view.held = true; hold.stop() }
        onContentHeightChanged: if (view.timed) view.scrollToCurrent(true)
        onMovementEnded: if (view.held) hold.restart()
        // a swipe across the words takes it away too; an upright drag scrolls them; r45 (timed): a
        // tap on a line plays from it
        SwipeArea {
            width: 480
            height: Math.max(column.height, flick.height)
            onSwipingChanged: view.tracking = swiping
            onDxChanged: view.dragX = swiping ? dx : 0
            onSwiped: if (direction < 0) view.open = false
            onTapped: view.tapAt(lastY)
        }
        Column {
            id: column
            width: 480
            // the song, under the title as on Sony's player screen (its title, then its artist)
            SCmnLabel {
                objectName: "patchmanNetLyricsSong"
                x: 20
                width: 440
                height: 64
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: view.net ? [view.net.title, view.net.artist].filter(function (s) { return s.length > 0 }).join(" — ") : ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNetLyricsText"
                x: 20
                width: 440
                visible: !view.timed
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                lineHeightMode: Text.FixedHeight
                lineHeight: 52
                text: view.found && !view.timed ? view.answer.text : ""
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            // r45 (timed): a text for each line, the one being sung white
            Column {
                id: lineColumn
                objectName: "patchmanNetLyricsLines"
                width: 480
                visible: view.timed
                Repeater {
                    id: lineRepeater
                    model: view.lines ? view.lines.length : 0
                    SCmnLabel {
                        objectName: "patchmanNetLyricsLine"
                        x: 20
                        width: 440
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                        lineHeightMode: Text.FixedHeight
                        lineHeight: 52
                        text: view.lines ? view.lines[index][1] : ""
                        color: index === view.current ? viewstyle.textcolor.L1 : viewstyle.textcolor.L3
                        font.pixelSize: viewstyle.textsize.M
                        font.weight: Font.Light
                    }
                }
            }
            SCmnLabel {
                objectName: "patchmanNetLyricsSource"
                x: 20
                width: 440
                height: implicitHeight + 64
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                visible: text !== ""
                text: view.found ? (view.answer.source || "") : ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml) and scroll indicator
    ListEdges { list: flick }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.visible && flick.height < flick.contentHeight
    }
    // loading, no lyrics, no answer
    Column {
        objectName: "patchmanNetLyricsStatus"
        anchors.horizontalCenter: parent.horizontalCenter
        y: title.height + (view.height - title.height - height) / 2
        spacing: 24
        visible: !view.found
        SCmnLabel {
            objectName: "patchmanNetLyricsMessage"
            width: 440
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: Tn.t(view.loading ? "Loading…"
                       : !view.failed ? "No lyrics for this song."
                       : view.net && !view.net.online ? "Connect to Wi-Fi to use YouTube Music."
                       : "YouTube Music did not answer.") + viewstyle.empty_string
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.M
            font.weight: Font.Light
        }
        GeneralSimpleButton {
            objectName: "patchmanNetLyricsTryAgain"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: view.failed
            height: 58
            minimum_width: 240
            maximum_width: 240
            text: Tn.t("Try again") + viewstyle.empty_string
            text_size: viewstyle.textsize.M
            text_weight: Font.Light
            onClicked: view.refresh()
        }
    }
}
