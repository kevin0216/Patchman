import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NetText.js" as Tn
import "../common"

// YouTube Music lyrics under Now Playing's header
Rectangle {
    id: view
    objectName: "patchmanNetLyrics"
    property var net: null
    property bool open: false
    // answer from netplayd, null while loading
    property var answer: null
    readonly property bool loading: answer === null
    readonly property bool found: !!answer && answer.st === "ok" && !!answer.text
    readonly property bool failed: !!answer && answer.st === "error"
    // If the song has none, then Lyrics stays disabled until the next song
    readonly property bool none: !!answer && answer.st === "none" && answerKey === songKey
    // timed lines, current: sung line (-1 before the first)
    readonly property var lines: found && answer.lines && answer.lines.length > 0 ? answer.lines : null
    readonly property bool timed: lines !== null
    property int current: -1
    color: viewstyle.bgcolor.D1
    // sung line 36 px bold, others 26 px (Sony's sizes)
    readonly property int lineSize: viewstyle.textsize.M
    readonly property int currentSize: viewstyle.textsize.LL || (viewstyle.textsize.L + 6)
    readonly property real grow: currentSize / lineSize
    // No lyrics, close
    onAnswerChanged: if (open && answer && answer.st === "none") open = false
    MouseArea { anchors.fill: parent }   // nothing under it takes a tap

    // song keys: playing one and the one the answer is for
    readonly property string songKey: net ? net.queueIndex + "/" + net.title + "/" + net.artist : ""
    property string answerKey: ""
    function refresh() {
        if (!net) return
        answer = null
        var key = songKey
        askedKey = key
        net.requestLyrics(function (l) {
            view.answer = l
            view.answerKey = key
            flick.contentY = 0
        })
    }
    // If the network changed and YouTube did not answer, then ask again
    function retry() { if (open && failed) refresh() }
    // Opened again on the same song, keep the answer
    onOpenChanged: {
        if (open) { if (!answer || failed || answerKey !== songKey) refresh(); else if (timed) { rebase(); place.restart() } }
        else if (net) net.cancelLyrics()
    }
    onSongKeyChanged: if (open && seen) refresh()

    ///////////////////////
    // Timed Line Follow //
    ///////////////////////
    // position in ms: basePos at baseAt plus the clock, lead added
    readonly property int lead: 200
    // still while nobody sees it (page behind Home, screen off)
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    readonly property bool seen: visible && screenLit
    onSeenChanged: {
        if (!seen || !open) return
        if (askedKey !== songKey) refresh()      // the song changed meanwhile
        else if (timed) { rebase(); place.restart() }
    }
    property string askedKey: ""
    readonly property bool running: open && timed && seen && !!net && net.st === "playing" && !net.buffering
    readonly property real reported: net ? net.pos : 0
    property real basePos: 0
    property real baseAt: 0
    property bool ticking: false
    property bool back: false        // next line may be earlier (seek, new answer)
    property var seekHold: null      // pending tap seek: {until}
    property bool held: false        // finger scrolled, no follow until 4 s after
    function posNow() { return ticking ? basePos + (Date.now() - baseAt) : basePos }
    // Rebase the position on a reading (or play, pause, open)
    function rebase() {
        if (!open || !timed) { ticking = false; follow.stop(); return }
        var guess = posNow()
        var p = running ? reported * 1000 + lead : ticking ? guess : reported * 1000
        // If a tap seek is pending, then ignore older readings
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
    // Find the line (binary search) and wake at the next line's start
    function update() {
        if (!timed || !lines) { current = -1; follow.stop(); return }   // lines first, as the answer goes
        var p = posNow(), n = lines.length, lo = 0, hi = n - 1, i = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1
            if (lines[mid][0] <= p) { i = mid; lo = mid + 1 } else hi = mid - 1
        }
        // A reading a bit behind the clock doesn't take the line back
        if (!back && i === current - 1 && lines[current][0] - p < 400) i = current
        back = false
        current = i
        if (ticking && i + 1 < n) { follow.interval = Math.max(20, Math.ceil(lines[i + 1][0] - p) + 5); follow.restart() }
        else follow.stop()
    }
    Timer { id: follow; onTriggered: view.update() }
    // after the lines take the change (bold and room)
    onCurrentChanged: if (!held) soon.restart()
    Timer { id: soon; interval: 1; onTriggered: view.scrollToCurrent(false) }
    // New answer, place at once (again after layout)
    onLinesChanged: { current = -1; back = true; held = false; hold.stop(); rebase(); if (timed) place.restart() }
    Timer { id: place; interval: 50; onTriggered: view.scrollToCurrent(true) }
    // Centre the sung line (at once or over 400 ms)
    function settledMiddle(i) {
        var y = 0, it = lineRepeater.itemAt(i)
        for (var j = 0; j < i; j++) { var r = lineRepeater.itemAt(j); if (r) y += r.settled }
        return lineColumn.y + y + (it ? it.settled / 2 : 0)
    }
    function scrollToCurrent(now) {
        if (!timed || held || flick.dragging || flick.flicking) return
        var y = settledMiddle(Math.max(0, current)) - flick.height / 2
        y = Math.max(0, Math.min(y, flick.contentHeight - flick.height))
        scroll.stop()
        if (now) { flick.contentY = y; return }
        if (Math.abs(y - flick.contentY) < 1) return
        scroll.to = y
        scroll.start()
    }
    NumberAnimation { id: scroll; target: flick; property: "contentY"; duration: 400; easing.type: Easing.InOutQuad }
    Timer { id: hold; interval: 4000; onTriggered: { view.held = false; view.scrollToCurrent(false) } }
    // Tap on a line (content y), seek to its start
    function tapAt(y) {
        if (!timed || !lines || !net || net.src !== "yt" || !net.active || answerKey !== songKey) return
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

    Flickable {
        id: flick
        objectName: "patchmanNetLyricsList"
        anchors.fill: parent
        visible: view.found
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        // A finger scroll pauses following for 4 s
        onMovementStarted: { scroll.stop(); view.held = true; hold.stop() }
        // not while a line grows or shrinks
        onContentHeightChanged: if (view.timed && !scroll.running) view.scrollToCurrent(true)
        onMovementEnded: if (view.held) hold.restart()
        // Drag scrolls, tap on a timed line plays from it
        SwipeArea {
            width: 480
            height: Math.max(column.height, flick.height)
            onTapped: view.tapAt(lastY)
        }
        Column {
            id: column
            width: 480
            // room above (half the view when timed, to centre the first)
            Item { width: 1; height: view.timed ? Math.round(flick.height / 2) : 24 }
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
            // Timed lines, one text each
            Column {
                id: lineColumn
                objectName: "patchmanNetLyricsLines"
                width: 480
                visible: view.timed
                Repeater {
                    id: lineRepeater
                    model: view.lines ? view.lines.length : 0
                    Item {
                        id: row
                        objectName: "patchmanNetLyricsLine"
                        width: 480
                        readonly property string text: view.lines && view.lines[index] ? view.lines[index][1] : ""
                        readonly property bool sung: index === view.current
                        // 0 a line, 1 sung, in between while growing or shrinking
                        property real k: sung ? 1 : 0
                        Behavior on k { enabled: view.seen; NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                        readonly property real boldHeight: bold.item ? bold.item.height : plain.height
                        height: plain.height + (boldHeight - plain.height) * k
                        // room once grown or shrunk
                        readonly property real settled: sung ? boldHeight : plain.height
                        SCmnLabel {
                            id: plain
                            objectName: "patchmanNetLyricsLinePlain"
                            x: 20
                            anchors.verticalCenter: parent.verticalCenter
                            width: 440
                            opacity: Math.max(0, 1 - row.k * 1.6)
                            visible: row.k < 1
                            scale: 1 + (view.grow - 1) * row.k
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            lineHeightMode: Text.FixedHeight
                            lineHeight: 52
                            text: row.text
                            color: viewstyle.textcolor.L3
                            font.pixelSize: view.lineSize
                            font.weight: Font.Light
                        }
                        // bold text, only while sung or shrinking back
                        Loader {
                            id: bold
                            x: 20
                            anchors.verticalCenter: parent.verticalCenter
                            active: row.sung || row.k > 0
                            opacity: Math.min(1, row.k * 1.6)
                            scale: 1 / view.grow + (1 - 1 / view.grow) * row.k
                            sourceComponent: SCmnLabel {
                                objectName: "patchmanNetLyricsLineSung"
                                width: 440
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                lineHeightMode: Text.FixedHeight
                                lineHeight: 68
                                text: row.text
                                color: viewstyle.textcolor.L1
                                font.pixelSize: view.currentSize
                                font.weight: Font.Bold
                            }
                        }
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
            // room below (half the view when timed, to centre the last)
            Item { width: 1; height: view.timed ? Math.round(flick.height / 2) : 0 }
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
    // Loading, no lyrics, no answer
    Column {
        objectName: "patchmanNetLyricsStatus"
        anchors.horizontalCenter: parent.horizontalCenter
        y: (view.height - height) / 2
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
