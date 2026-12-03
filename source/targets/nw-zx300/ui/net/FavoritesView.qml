import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NetText.js" as Tn
import "../common"

// NW-ZX300 port r39: the network player's Favorites beside Now Playing on the right, as Sony's
// player has its bookmark list there: a swipe to the left on Now Playing brings it in (it follows
// the finger), a swipe to the right or Back takes it away. Laid out as Up next (QueueView: Sony's
// playing list rows). It reads netplayd's "library favorites" page each time it opens; a song plays
// from there and the songs after it follow (netplayd plays a list page on), an album or playlist
// opens on the YouTube Music page.
Rectangle {
    id: view
    objectName: "patchmanNetFavorites"
    property var net: null
    property bool open: false
    property var page: null          // the page as netplayd sent it (or { error })
    property bool loading: false
    property var rows: []            // { si, ii, item } for each item of the page
    property real peek: 0            // how far Now Playing's swipe has pulled it in (0 … width)
    property real dragX: 0           // a swipe on it to the right, while the finger is down
    property bool tracking: false
    signal browse(string id, string title)
    signal rowOptions(var page, int si, int ii)   // r39: a row's context button (Sony's, at the right)
    color: viewstyle.bgcolor.D1
    x: open ? Math.max(0, dragX) : width - Math.max(0, Math.min(width, peek))
    visible: x < width
    Behavior on x { enabled: !view.tracking && view.animate; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    // r39: placed at once when it gets its width (made at width 0, it slid across as the page opened)
    property bool animate: false
    onWidthChanged: if (width > 0 && !animate) settleView.start()
    Timer { id: settleView; interval: 1; onTriggered: view.animate = true }
    SwipeArea {
        anchors.fill: parent
        onSwipingChanged: view.tracking = swiping
        onDxChanged: view.dragX = swiping ? dx : 0
        onSwiped: if (direction > 0) view.open = false
    }

    function refresh() {
        if (!net) return
        loading = true
        net.requestPage("library", "favorites", function (p) {
            var r = [], secs = p.sections || []
            for (var s = 0; s < secs.length; s++) {
                var items = secs[s].items || []
                for (var i = 0; i < items.length; i++) r.push({ si: s, ii: i, item: items[i] })
            }
            view.page = p
            view.rows = r
            view.loading = false
        })
    }
    onOpenChanged: if (open) refresh()
    function choose(row) {
        if (!page) return
        if (row.item.v) { net.play(page.id, row.si, row.ii); open = false }
        else if (row.item.b) { open = false; browse(row.item.b, row.item.t || "") }
    }
    function clock(secs) {
        if (!(secs > 0)) return ""
        var m = Math.floor(secs / 60), s = Math.floor(secs % 60)
        return m + ":" + (s < 10 ? "0" : "") + s
    }

    ScreenTitleArea {
        id: title
        objectName: "patchmanNetFavoritesTitle"
        visibleMusicLibraryTopicon: false
        height: 86
        titleText: Tn.t("Favorites") + viewstyle.empty_string
        fontWeight: Font.Light
    }
    ListView {
        id: list
        objectName: "patchmanNetFavoritesList"
        anchors.top: title.bottom
        // only as tall as its rows: the space below them is the panel's, where a swipe takes it away
        height: Math.min(view.rows.length * 85, view.height - title.height)
        width: 480
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: view.rows
        delegate: Item {
            id: row
            width: 480
            height: 85
            readonly property var it: modelData.item
            readonly property bool current: !!view.net && view.net.title !== "" && row.it.t === view.net.title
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
                width: 292
                height: 36
                verticalAlignment: Text.AlignVCenter
                clip: true
                text: row.it.t || "—"
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: row.current ? Font.Normal : Font.Light
                Image {
                    anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
                    visible: name.implicitWidth > 244
                    source: visible ? (tap.tapping ? "qrc:/ic_list_item_mask_right_pressed.png" : "qrc:/ic_list_item_mask_right.png") : ""
                }
            }
            SCmnLabel {
                id: sub
                anchors.top: name.bottom
                anchors.left: name.left
                width: 212
                height: 32
                verticalAlignment: Text.AlignVCenter
                clip: true
                text: row.it.s || ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
                Image {
                    anchors { top: parent.top; right: parent.right; bottom: parent.bottom }
                    visible: sub.implicitWidth > 164
                    source: visible ? (tap.tapping ? "qrc:/ic_list_item_mask_right_pressed.png" : "qrc:/ic_list_item_mask_right.png") : ""
                }
            }
            SCmnLabel {
                anchors.top: sub.top
                anchors.bottom: sub.bottom
                anchors.left: sub.right
                width: 80
                horizontalAlignment: Text.AlignRight
                verticalAlignment: Text.AlignVCenter
                text: view.clock(row.it.d || 0)
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: 480; height: 1; color: "#333333" }
            SwipeArea {
                id: tap
                objectName: "patchmanNetFavoritesRow"
                anchors.fill: parent
                onTapped: view.choose(modelData)
                onSwipingChanged: view.tracking = swiping
                onDxChanged: view.dragX = swiping ? dx : 0
                onSwiped: if (direction > 0) view.open = false
            }
            // Sony's context button: the row's options (Play next, Add to queue, favourites)
            Image {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                source: more.tapping ? "qrc:/btn_launch_context_pressed.png" : "qrc:/btn_launch_context_normal.png"
            }
            // (r39: a swipe across it is still a swipe)
            SwipeArea {
                id: more
                objectName: "patchmanNetFavoritesContext"
                anchors.right: parent.right
                width: 84
                height: parent.height
                onTapped: if (view.page) view.rowOptions(view.page, modelData.si, modelData.ii)
                onSwipingChanged: view.tracking = swiping
                onDxChanged: view.dragX = swiping ? dx : 0
                onSwiped: if (direction > 0) view.open = false
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: list }
    // r39: no scroll bar: Sony's (SCmnScrollBarForContentsList) is its index bar, made for lists
    // with initial letters to drag through; without them it showed a bar that did not follow.
    SCmnLabel {
        objectName: "patchmanNetFavoritesEmpty"
        anchors.horizontalCenter: parent.horizontalCenter
        y: title.height + (view.height - title.height - height) / 2
        width: 440
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: view.rows.length === 0
        text: (view.loading ? Tn.t("Loading…")
               : view.page && view.page.error ? Tn.tm(view.page.error)
               : Tn.t("No favorites yet.")) + viewstyle.empty_string
        color: viewstyle.textcolor.L2
        font.pixelSize: viewstyle.textsize.M
        font.weight: Font.Light
    }
}
