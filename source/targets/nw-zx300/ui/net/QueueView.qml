import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NetText.js" as Tn
import "../common"

// Up next panel left of Now Playing
Rectangle {
    id: view
    objectName: "patchmanNetQueue"
    property var net: null
    property bool open: false
    property var queue: ({ idx: 0, items: [] })
    property real peek: 0        // pulled in by Now Playing's swipe (0 ... width)
    property real dragX: 0       // left swipe while the finger is down
    property bool tracking: false
    signal rowOptions(int i, var item)
    color: viewstyle.bgcolor.D1
    x: open ? Math.min(0, dragX) : -width + Math.max(0, Math.min(width, peek))
    visible: x > -width
    Behavior on x { enabled: !view.tracking && view.animate; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    // Place at once on first width (else it slides in from 0)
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
            // Not while a row is held (it would drop it)
            if (view.dragging) return
            view.show(q)
        })
    }
    // new queue, keep the scroll
    function show(q) {
        var y = list.contentY
        view.queue = q
        list.contentY = Math.max(0, Math.min(y, q.items.length * 85 - list.height))
    }
    onOpenChanged: if (open) refresh()

    ///////////////////
    // Drag and Drop //
    ///////////////////
    property int dragFrom: -1
    property int dragTo: -1
    property real dragViewY: 0      // finger in list coordinates
    property real grabY: 0          // grab point in the row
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
    // place under the held row's middle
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
        show({ idx: idx, items: items })          // at once, netplayd's own follows
        net.moveQueued(from, it.v || it.url || "", to)
    }
    // Scroll when the held row is near the top or bottom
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
    // If the queue moves on while shown, then read it again
    readonly property string queueKey: net ? net.queueIndex + "/" + net.queueLength + "/" + net.title + "/" + net.shuffle + "/" + net.queueVersion : ""
    onQueueKeyChanged: if (open) refresh()

    // Row options (context button)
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
        // Sony's qsTr("020030") only translates in its own file
        titleText: Tn.t("Up next") + viewstyle.empty_string
        fontWeight: Font.Light
    }
    // Autoplay under the title (a swipe across it closes the list too)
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
            // Disabled while netplayd is offline (choice kept)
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
        // Only as tall as its rows, a swipe below them closes the panel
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
            // held (follows the finger) or making room for the held one
            readonly property bool lifted: view.dragFrom === index
            readonly property real shift: !view.dragging || lifted ? 0
                : view.dragFrom < view.dragTo && index > view.dragFrom && index <= view.dragTo ? -85
                : view.dragFrom > view.dragTo && index >= view.dragTo && index < view.dragFrom ? 85 : 0
            z: lifted ? 10 : 0
            transform: Translate {
                y: row.lifted ? view.dragViewY + list.contentY - view.grabY - row.y : row.shift
                Behavior on y { enabled: !row.lifted && view.dragging; NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
            }
            // Floating look while held (raised, lighter, outlined)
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
                // room for the context button, format only on the current song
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
                // current song's format (others known once played)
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
                // If the playing entry has no length, then use the stream's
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
                // held still, drag and drop
                holdable: true
                onHeld: view.lift(index, tap, at)
                onHeldMove: view.dragMove(tap, at)
                onDropped: view.drop()
            }
            // Sony's context button (a swipe across it is still a swipe)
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
    // No scroll bar (Sony's is an index bar for lettered lists)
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
