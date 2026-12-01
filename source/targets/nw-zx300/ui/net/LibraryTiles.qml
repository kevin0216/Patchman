import QtQuick 2.3
import "qrc:/parts"
import "NetText.js" as Tn

// NW-ZX300 port r16: two more tiles on the Home screen's library grid beside Sony's own (r43: three,
// the card emulator's too; the grid's
// model is Sony's C++ list, so these are drawn beside it, in cells of their own): YouTube Music and
// the DLNA receiver. Loaded by the grid (qrc:/components/LibraryIcon.qml, 0x5f7d91, as `pmTiles`),
// which counts them in its pages through `extraCount` and reports its own count in `baseCount`.
// Each tile is drawn as the grid draws Sony's: Sony's tile colour under a 220x88 image with the
// icon cut out, the label to its right; the pressed image while pressed.
//
// r42: the tiles move like Sony's. Sony's grid rearranges its tiles itself: a long press lifts a
// tile (Sony's "selected" image, 1.2x, under the finger), dragging it over another cell moves it
// there (Sony's C++ list moves the row, the other tiles slide over 300 ms; near a page's edge the
// page turns, and the tile pushed across flies to the other page), and letting go drops it into
// its cell and has Sony save its order. The grid's touch handling (Sony's MouseArea, `loc`) now
// works in display slots, the cells as they are on screen, and asks this file what is in each:
//   at(x, y)      the slot at a point of the page shown;
//   get(slot)     the tile there, Sony's row or one of these (as Sony's rows: id, images, colour,
//                 name; the lifted image is the pressed one, as Sony's selected images are);
//   slotOf(i)     the slot of Sony's row i: Sony's tiles fill the slots these do not take, in
//                 Sony's order (its delegates are shifted there, so Sony's rows stay Sony's);
//   move(a, b)    the tile in slot a moves to slot b: these take their new slots, and when one of
//                 Sony's tiles changes place among Sony's, Sony's own iconMove(from, to) is sent
//                 with Sony's row numbers, so Sony's saved order is always an order of its tiles;
//   moveEnd()     the drag is over: these save their slots, Sony saves its order (iconMoveEnd)
//                 when one of its tiles moved;
//   touch(slot)   a tap: these open their page (Contents' openNetPanel), Sony's go to touchAt with
//                 Sony's row number.
// Without this file the grid is Sony's own. The slots are kept in /data/sony-peq/runtime/
// home-tiles.json ({"music": 0, "dlna": 9}; {} or no file: after Sony's tiles, as before r42) and
// read at start. With fewer of Sony's tiles shown (Sony's Library icon settings), a saved slot past
// the end becomes the last one; Sony's "initialize icon display" puts these after Sony's again.
Item {
    id: tiles
    objectName: "patchmanNetTiles"
    property var grid: null
    property string imageDir: "file:///system/vendor/sony-peq/ui/net/images/"
    property string stateUrl: "file:///data/sony-peq/runtime/home-tiles.json"
    readonly property var entries: [
        { key: "music", label: "YouTube Music", image: "net_music" },
        { key: "dlna", label: "DLNA", image: "net_receiver" },
        // r43 (owner's request): the card emulator (ui/nfc), opened over Home as the others are
        { key: "nfc", label: "Card emulator", image: "net_card" }
    ]
    function labelOf(d) { return Tn.t(d.label) }
    // the tiles' ids in the grid (Sony's rows have small ids; -1 is Sony's "none")
    readonly property int firstId: 9000
    // Sony's tile colour, taken from its first tile (the theme sets it)
    property string backColor: "#ffffff"
    readonly property int total: grid ? grid.baseCount + entries.length : 0
    property var saved: []        // the slots kept in home-tiles.json, one per entry; [] after Sony's
    property var slots: []        // the slots the tiles stand in, one per entry
    property bool sonyMoved: false
    property bool netMoved: false
    property var reader: null
    property var writer: null

    function attach(g) {
        grid = g
        grid.extraCount = entries.length
        grid.bindingOnListChanged()
        layout()
        refreshColor()
        home = find("iconListInitialize")
        load()
    }
    property QtObject home: null      // Home's Contents.qml, for Sony's "initialize icon display"
    Connections {
        target: tiles.home
        ignoreUnknownSignals: true
        onIconListInitialize: tiles.reset()
    }
    function refreshColor() {
        if (!grid || !grid.list || grid.baseCount < 1) return
        var first = grid.list.get(0)
        if (first && first.back_color) backColor = first.back_color
    }
    Connections {
        target: tiles.grid
        ignoreUnknownSignals: true
        onBaseCountChanged: { tiles.layout(); tiles.refreshColor() }
    }
    // the nearest item above that has `name` (Home's Contents.qml: openNetPanel, iconListInitialize)
    function find(name) {
        var p = tiles.parent
        while (p) {
            if (typeof p[name] === "function") return p
            p = p.parent
        }
        return null
    }

    // ---- slots -----------------------------------------------------------------------------------
    // The slots asked for (pref, one per entry) in a grid of n cells: in their order, each at most
    // as far as leaves room for the ones after it, each after the one before. None: the last ones.
    function place(pref, n) {
        var k = entries.length, out = [], i
        if (!pref || pref.length !== k) {
            for (i = 0; i < k; i++) out.push(n - k + i)
            return out
        }
        var order = []
        for (i = 0; i < k; i++) order.push(i)
        order.sort(function (a, b) { return pref[a] - pref[b] || a - b })
        var prev = -1
        for (i = 0; i < k; i++) {
            prev = Math.max(prev + 1, Math.min(pref[order[i]], n - k + i))
            out[order[i]] = prev
        }
        return out
    }
    function layout() {
        if (grid) slots = place(saved, total)
    }
    function sonyIndex(slot) {
        if (slot < 0 || slots.indexOf(slot) >= 0) return -1
        var n = slot
        for (var i = 0; i < slots.length; i++) if (slots[i] < slot) n--
        return n
    }
    function slotOf(i) {
        var s = slots.slice().sort(function (a, b) { return a - b }), n = i
        for (var j = 0; j < s.length; j++) if (s[j] <= n) n++
        return n
    }
    function at(x, y) {
        if (!grid || x < 0 || y < 0) return -1
        var c = Math.floor(x / grid.cellWidth), r = Math.floor(y / grid.cellHeight)
        if (c >= grid.columnCount || r >= grid.rowCount) return -1
        var s = grid.pageIndex * grid.iconCountPerPage + r * grid.columnCount + c
        return s < total ? s : -1
    }
    function get(slot) {
        var e = slots.indexOf(slot)
        if (e < 0) return grid.list.get(slot < 0 ? slot : sonyIndex(slot))
        var d = entries[e], img = imageDir + d.image
        return { id: firstId + e, file_name: img + "_normal.png", pressed_file_name: img + "_pressed.png",
                 selected_file_name: img + "_pressed.png", back_color: backColor, icon_name: labelOf(d) }
    }
    function move(from, to) {
        if (!grid || from === to || from < 0 || to < 0 || from >= total || to >= total) return
        var line = [], i, e
        for (i = 0; i < total; i++) {
            e = slots.indexOf(i)
            line.push(e >= 0 ? { net: e } : { sony: sonyIndex(i) })
        }
        var t = line.splice(from, 1)[0]
        line.splice(to, 0, t)
        var next = slots.slice(), sony = 0, sonyTo = -1
        for (i = 0; i < line.length; i++) {
            if (line[i].net !== undefined) next[line[i].net] = i
            else { if (line[i] === t) sonyTo = sony; sony++ }
        }
        for (i = 0; i < next.length; i++) if (next[i] !== slots[i]) netMoved = true
        slots = next
        if (t.sony !== undefined && sonyTo !== t.sony) {
            sonyMoved = true
            grid.iconMove(t.sony, sonyTo)
        }
    }
    function moveEnd() {
        if (netMoved) {
            netMoved = false
            var def = place([], total), same = true
            for (var i = 0; i < slots.length; i++) if (slots[i] !== def[i]) same = false
            saved = same ? [] : slots.slice()
            save()
        }
        if (sonyMoved) {
            sonyMoved = false
            grid.iconMoveEnd()
        }
    }
    function touch(slot) {
        var e = slots.indexOf(slot)
        if (e < 0) {
            grid.touchAt(slot < 0 ? slot : sonyIndex(slot))
            return
        }
        var h = find("openNetPanel")
        if (h) h.openNetPanel(entries[e].key)
    }
    // Sony's "initialize icon display" (Home's option menu): these go after Sony's tiles again
    function reset() {
        saved = []
        layout()
        save()
    }

    // ---- home-tiles.json -------------------------------------------------------------------------
    function parse(text) {
        try {
            var o = JSON.parse(text), out = []
            for (var i = 0; i < entries.length; i++) {
                var v = o[entries[i].key]
                // r43: a tile newer than the file (the card emulator) goes after Sony's tiles, and the
                // others keep the places the owner gave them
                if (v === undefined) { out.push(1000000); continue }
                if (typeof v !== "number" || v < 0 || v !== Math.floor(v)) return []
                out.push(v)
            }
            return out
        } catch (err) {
            return []
        }
    }
    function load() {
        var x = new XMLHttpRequest()
        reader = x
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE || tiles.writer) return
            tiles.saved = tiles.parse(x.responseText)
            tiles.layout()
        }
        x.open("GET", stateUrl)
        x.send()
    }
    function save() {
        var o = {}
        for (var i = 0; i < saved.length; i++) o[entries[i].key] = saved[i]
        var x = new XMLHttpRequest()
        writer = x
        x.open("PUT", stateUrl)
        x.send(JSON.stringify(o) + "\n")
    }

    // ---- the tiles ---------------------------------------------------------------------------------
    Repeater {
        model: tiles.grid && tiles.grid.baseCount > 0 ? tiles.entries : []
        delegate: Item {
            id: cell
            objectName: "patchmanNetTile_" + modelData.key
            readonly property int tileId: tiles.firstId + index
            readonly property int slot: index < tiles.slots.length ? tiles.slots[index] : tiles.grid.baseCount + index
            readonly property int page: Math.floor(slot / tiles.grid.iconCountPerPage)
            readonly property int inPage: slot % tiles.grid.iconCountPerPage
            // lifted (under the finger) or pushed across a page (Sony's flying copy shows): hidden,
            // as Sony's tiles are; pressed: Sony's pressed image
            readonly property bool lifted: tiles.grid.delegateCurrentId === tileId || tiles.grid.delegatePagingId === tileId
            readonly property bool pressed: !!tiles.grid.swipeArea && tiles.grid.swipeArea.pressedId === tileId
            visible: !lifted
            x: page * tiles.grid.width + (inPage % 2) * tiles.grid.cellWidth
            y: Math.floor(inPage / 2) * tiles.grid.cellHeight
            width: tiles.grid.cellWidth
            height: tiles.grid.cellHeight
            // while a tile is being moved, the others slide to their new cells as Sony's do
            Behavior on x { enabled: tiles.grid.iconAnimation; NumberAnimation { duration: tiles.grid.icon_move_duration } }
            Behavior on y { enabled: tiles.grid.iconAnimation; NumberAnimation { duration: tiles.grid.icon_move_duration } }
            Rectangle {
                anchors { fill: image; margins: tiles.grid.color_parts_margin }
                color: tiles.backColor
            }
            Image {
                id: image
                anchors.top: parent.top
                anchors.topMargin: tiles.grid.icon_image_top_margin
                anchors.left: parent.left
                anchors.leftMargin: (cell.slot % 2) === 0 ? tiles.grid.icon_leftside_left_margin : tiles.grid.icon_rightside_left_margin
                fillMode: Image.PreserveAspectFit
                smooth: true
                source: tiles.imageDir + modelData.image + (cell.pressed ? "_pressed.png" : "_normal.png")
            }
            SCmnLabel {
                width: tiles.grid.icon_label_width
                anchors { top: image.top; bottom: image.bottom; right: image.right }
                lineHeightMode: Text.FixedHeight
                lineHeight: tiles.grid.icon_label_line_spacing
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignLeft
                font { pixelSize: tiles.grid.icon_label_pixel_size; weight: Font.Light }
                wrapMode: Text.Wrap
                color: tiles.grid.icon_label_color
                text: tiles.labelOf(modelData) + viewstyle.empty_string
            }
        }
    }
}
