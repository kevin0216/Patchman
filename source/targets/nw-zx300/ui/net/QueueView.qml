import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NetText.js" as Tn
import "../common"

// NW-ZX300 port r24: Up next — the network player's queue (netplayd's queue.json); tap a song to
// play it; the Autoplay switch (YouTube Music's suggestions follow when the queue ends). Slides
// up over Now Playing; Back closes it.
// r33: laid out as Sony's own playing list (再生リスト, the scheduled list its player opens:
// ScreenTitleArea, rows of 84 + 1 px: the number, the title in L and the artist
// in S beside it, the format and the length on the right, Sony's current-song indicator under the
// number, its pressed background and right-hand fade). Autoplay follows the songs (r39: above them).
// r39: beside Now Playing on the left, as Sony's player has its playing list: a swipe to the right
// on Now Playing brings it in (it follows the finger), a swipe to the left or Back takes it away.
// Each row has Sony's context button: Play next and Remove from Up next (not the song playing
// now), Add to / Remove from favorites (Now Playing shows them in its options menu). A row held
// still for a moment is picked up: drag it up or down (the others make room; near the top or bottom
// the list scrolls) and let go to put it there.
Rectangle {
    id: view
    objectName: "patchmanNetQueue"
    property var net: null
    property bool open: false
    property var queue: ({ idx: 0, items: [] })
    property real peek: 0        // how far Now Playing's swipe has pulled it in (0 … width)
    property real dragX: 0       // a swipe on it to the left, while the finger is down
    property bool tracking: false
    signal rowOptions(int i, var item)
    color: viewstyle.bgcolor.D1
    x: open ? Math.min(0, dragX) : -width + Math.max(0, Math.min(width, peek))
    visible: x > -width
    Behavior on x { enabled: !view.tracking && view.animate; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    // r39: placed at once when it gets its width (made at width 0, it slid across as the page opened)
    property bool animate: false
    onWidthChanged: if (width > 0 && !animate) settleView.start()
    Timer { id: settleView; interval: 1; onTriggered: view.animate = true }
    SwipeArea {
        anchors.fill: parent
        onSwipingChanged: view.tracking = swiping
        onDxChanged: view.dragX = swiping ? dx : 0
        onSwiped: if (direction < 0) view.open = false
    }

    function refresh() {
        if (!net) return
        net.requestQueue(function (q) {
            // (not while a row is held: it would drop it; the move itself makes netplayd tell again)
            if (view.dragging) return
            view.show(q)
        })
    }
    // a new queue, the list where it was scrolled to
    function show(q) {
        var y = list.contentY
        view.queue = q
        list.contentY = Math.max(0, Math.min(y, q.items.length * 85 - list.height))
    }
    onOpenChanged: if (open) refresh()

    // r39: drag and drop
    property int dragFrom: -1
    property int dragTo: -1
    property real dragViewY: 0      // the finger, in the list's coordinates
    property real grabY: 0          // where in the row it was held
    readonly property bool dragging: dragFrom >= 0
    function lift(i, area, at) {
        if (queue.items.length < 2) return
        grabY = at
        dragViewY = area.mapToItem(list, 0, at).y
        dragFrom = i
        dragTo = i
    }
    function dragMove(area, at) {
        if (!dragging) return
        dragViewY = area.mapToItem(list, 0, at).y
        retarget()
    }
    // the place under the held row's middle
    function retarget() {
        var mid = dragViewY + list.contentY - grabY + 42
        dragTo = Math.max(0, Math.min(queue.items.length - 1, Math.floor(mid / 85)))
    }
    function drop() {
        var from = dragFrom, to = dragTo
        dragFrom = -1
        dragTo = -1
        if (from < 0 || to < 0 || to === from || !net) return
        var items = queue.items.slice(0), it = items[from]
        items.splice(from, 1)
        items.splice(to, 0, it)
        var idx = queue.idx
        if (from === idx) idx = to
        else {
            if (from < idx) idx--
            if (to <= idx) idx++
        }
        show({ idx: idx, items: items })          // at once; netplayd's own follows
        net.moveQueued(from, it.v || it.url || "", to)
    }
    // near the list's top or bottom, it scrolls under the held row
    Timer {
        interval: 30
        repeat: true
        running: view.dragging
        onTriggered: {
            var step = view.dragViewY < 60 ? -8 : view.dragViewY > list.height - 60 ? 8 : 0
            if (!step) return
            var y = Math.max(0, Math.min(view.queue.items.length * 85 - list.height, list.contentY + step))
            if (y !== list.contentY) { list.contentY = y; view.retarget() }
        }
    }
    // the queue moves on (next song, suggestions added, shuffle): read it again while shown
    readonly property string queueKey: net ? net.queueIndex + "/" + net.queueLength + "/" + net.title + "/" + net.shuffle + "/" + net.queueVersion : ""
    onQueueKeyChanged: if (open) refresh()

    // r39: a row's options (its context button)
    function optionsOf(i, it) {
        var o = []
        if (!it) return o
        if (i !== queue.idx) {
            o.push({ label: Tn.t("Play next"), action: "next", icon: "qrc:/ic_option_add_to_playlists.png" })
            o.push({ label: Tn.t("Remove from Up next"), action: "remove", icon: "" })
        }
        if (it.src === "yt" && it.v) o.push({ label: Tn.t(it.fav ? "Remove from favorites" : "Add to favorites"), action: "fav", icon: "qrc:/ic_option_add_to_bookmark.png" })
        return o
    }
    function choose(i, it, action) {
        if (!net || !it) return
        var key = it.v || it.url || ""
        if (action === "fav") net.favQueued(i, key)
        else if (action === "next" || action === "remove") net.editQueued(i, key, action)
    }

    function clock(secs) {
        if (!(secs > 0)) return ""
        var m = Math.floor(secs / 60), s = Math.floor(secs % 60)
        return m + ":" + (s < 10 ? "0" : "") + s
    }

    ScreenTitleArea {
        id: title
        objectName: "patchmanNetQueueTitle"
        visibleMusicLibraryTopicon: false
        height: 86
        // (Sony's own title, qsTr("020030"), is translated only in its own file's context)
        titleText: Tn.t("Up next") + viewstyle.empty_string
        fontWeight: Font.Light
    }
    // r39: Autoplay pinned at the top, under the title (it was the list's footer); a swipe across it
    // takes the list away too, a tap is the checkbox's
    // (r42: the queue's songs are kept on the Walkman without a switch, as far as there is room:
    // netplayd's cache.rs; the first r42 builds had one under Autoplay)
    readonly property bool autoplayOffline: !!view.net && !view.net.online
    Item {
        id: autoplayBar
        anchors.top: title.bottom
        width: 480
        height: autoplayRow.height
        z: 1
        SettingItemCheckbox {
            id: autoplayRow
            objectName: "patchmanNetAutoplay"
            title: Tn.t("Autoplay") + viewstyle.empty_string
            // Sony's rows do not wrap: the line break is the text's own (as DSEE's row does)
            // r47 (owner: "autoplay option should be disabled when network unavailable (function
            // should also disable temporary under disconnect of network)"): Sony's disabled row
            // (its text in L3) while netplayd has no network, saying why; netplayd's Autoplay rests
            // meanwhile (player.rs end_early, offline_auto) and the choice is kept
            description: Tn.t(view.autoplayOffline ? "Off without the Internet" : "Similar songs play when\nthe queue ends") + viewstyle.empty_string
            enabled: !view.autoplayOffline
            checked: !!view.net && view.net.autoplay && !view.autoplayOffline
            onClicked: if (enabled) view.net.setAutoplay(!view.net.autoplay)
        }
        SwipeArea {
            width: parent.width
            height: autoplayRow.height
            onTapped: if (autoplayRow.enabled) autoplayRow.clicked()
            onSwipingChanged: view.tracking = swiping
            onDxChanged: view.dragX = swiping ? dx : 0
            onSwiped: if (direction < 0) view.open = false
        }
    }
    ListView {
        id: list
        objectName: "patchmanNetQueueList"
        anchors.top: autoplayBar.bottom
        // only as tall as its rows: the space below them is the panel's, where a swipe takes it away
        height: Math.min(view.queue.items.length * 85, view.height - title.height - autoplayBar.height)
        width: 480
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: !view.dragging
        model: view.queue.items
        delegate: Item {
            id: row
            width: 480
            height: 85
            readonly property bool current: index === view.queue.idx
            readonly property bool options: view.optionsOf(index, modelData).length > 0
            // r39: held (it follows the finger, over the others) or making room for the held one
            readonly property bool lifted: view.dragFrom === index
            readonly property real shift: !view.dragging || lifted ? 0
                : view.dragFrom < view.dragTo && index > view.dragFrom && index <= view.dragTo ? -85
                : view.dragFrom > view.dragTo && index >= view.dragTo && index < view.dragFrom ? 85 : 0
            z: lifted ? 10 : 0
            transform: Translate {
                y: row.lifted ? view.dragViewY + list.contentY - view.grabY - row.y : row.shift
                Behavior on y { enabled: !row.lifted && view.dragging; NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
            }
            // floating while held: raised a little (it pops up), on a lighter surface with an
            // outline and a shadow, the other rows dimmed
            scale: lifted ? 1.04 : 1
            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
            opacity: view.dragging && !lifted ? 0.5 : 1
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Rectangle {
                objectName: "patchmanNetQueueLifted"
                anchors.fill: parent
                visible: row.lifted
                color: "#2b2b2b"
                border.color: "#6a6a6a"
                border.width: 1
                Rectangle {
                    anchors.top: parent.bottom
                    width: parent.width
                    height: 10
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#cc000000" }
                        GradientStop { position: 1; color: "#00000000" }
                    }
                }
                Rectangle {
                    anchors.bottom: parent.top
                    width: parent.width
                    height: 6
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#00000000" }
                        GradientStop { position: 1; color: "#99000000" }
                    }
                }
            }
            Image {
                anchors.fill: parent
                visible: tap.tapping
                source: visible ? "qrc:/list_full_pressed.png" : ""
            }
            SCmnLabel {
                id: number
                y: 8
                width: 60
                height: 36
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: index + 1
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            Image {
                anchors.top: number.bottom
                width: 60
                height: 32
                fillMode: Image.Pad
                visible: row.current
                source: visible ? "qrc:/assets/images/music_player/ic_music_play_scheduled_list_current_contents_indicator.png" : ""
            }
            SCmnLabel {
                id: name
                anchors.top: number.top
                anchors.left: number.right
                anchors.leftMargin: 20
                // r39: room for the context button (as Favorites' rows); the format only beside
                // the current song
                width: row.current ? 212 : 292
                height: 36
                verticalAlignment: Text.AlignVCenter
                clip: true
                text: modelData.t || "—"
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: row.current ? Font.Normal : Font.Light
                Image {
                    anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
                    visible: name.implicitWidth > name.width - 48
                    source: visible ? (tap.tapping ? "qrc:/ic_list_item_mask_right_pressed.png" : "qrc:/ic_list_item_mask_right.png") : ""
                }
            }
            SCmnLabel {
                anchors.top: name.top
                anchors.bottom: name.bottom
                anchors.left: name.right
                width: 80
                visible: row.current
                horizontalAlignment: Text.AlignRight
                verticalAlignment: Text.AlignVCenter
                // the current song's format (the others are known once they play)
                text: row.current && view.net ? (view.net.format.split(" ")[0] || "") : ""
                color: view.net && view.net.hiRes ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            SCmnLabel {
                id: artist
                anchors.top: name.bottom
                anchors.left: name.left
                width: 212
                height: 32
                verticalAlignment: Text.AlignVCenter
                clip: true
                text: modelData.a || modelData.al || ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
                Image {
                    anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
                    visible: artist.implicitWidth > 164
                    source: visible ? (tap.tapping ? "qrc:/ic_list_item_mask_right_pressed.png" : "qrc:/ic_list_item_mask_right.png") : ""
                }
            }
            SCmnLabel {
                anchors.top: artist.top
                anchors.bottom: artist.bottom
                anchors.left: artist.right
                width: 80
                horizontalAlignment: Text.AlignRight
                verticalAlignment: Text.AlignVCenter
                // r39: the song playing now, when its entry has no length: the stream's
                text: view.clock(modelData.d || (row.current && view.net ? view.net.dur : 0))
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: 480; height: 1; color: "#333333" }
            SwipeArea {
                id: tap
                objectName: "patchmanNetQueueRow"
                anchors.fill: parent
                onTapped: view.net.playQueued(index)
                onSwipingChanged: view.tracking = swiping
                onDxChanged: view.dragX = swiping ? dx : 0
                onSwiped: if (direction < 0) view.open = false
                // r39: held still: drag and drop
                holdable: true
                onHeld: view.lift(index, tap, at)
                onHeldMove: view.dragMove(tap, at)
                onDropped: view.drop()
            }
            // r39: Sony's context button: the row's options (a swipe across it is still a swipe)
            Image {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                visible: row.options
                source: more.tapping ? "qrc:/btn_launch_context_pressed.png" : "qrc:/btn_launch_context_normal.png"
            }
            SwipeArea {
                id: more
                objectName: "patchmanNetQueueContext"
                readonly property int rowIndex: index
                anchors.right: parent.right
                width: 84
                height: parent.height
                visible: row.options
                onTapped: view.rowOptions(index, modelData)
                onSwipingChanged: view.tracking = swiping
                onDxChanged: view.dragX = swiping ? dx : 0
                onSwiped: if (direction < 0) view.open = false
            }
        }
        onCountChanged: if (view.open) positionViewAtIndex(Math.max(0, view.queue.idx), ListView.Beginning)
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: list }
    // r39: no scroll bar: Sony's (SCmnScrollBarForContentsList) is its index bar, made for lists
    // with initial letters to drag through; without them it showed a bar that did not follow.
    SCmnLabel {
        anchors.horizontalCenter: parent.horizontalCenter
        y: autoplayBar.y + autoplayBar.height + (view.height - autoplayBar.y - autoplayBar.height - height) / 2
        visible: view.queue.items.length === 0
        text: Tn.t("Nothing queued.") + viewstyle.empty_string
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.M
        font.weight: Font.Light
    }
}
