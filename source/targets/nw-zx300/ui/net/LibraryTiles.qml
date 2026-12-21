import QtQuick 2.3
import "qrc:/parts"
import "NetText.js" as Tn

// Extra Home library tiles (YouTube Music, DLNA, card emulator)
Item {
    id: tiles
    objectName: "patchmanNetTiles"
    property var grid: null
    property string imageDir: "file:///system/vendor/sony-peq/ui/net/images/"
    property string stateUrl: "file:///data/sony-peq/runtime/home-tiles.json"
    readonly property var entries: [
        { key: "music", label: "YouTube Music", image: "net_music" },
        { key: "dlna", label: "DLNA", image: "net_receiver" },
        // card emulator (ui/nfc)
        { key: "nfc", label: "Card emulator", image: "net_card" }
    ]
    function labelOf(d) { return Tn.t(d.label) }
    // tile ids in the grid (Sony's are small, -1 = none)
    readonly property int firstId: 9000
    // Sony's tile colour (Walkman One: COL in CFW/settings.txt)
    property string backColor: "#ffffff"
    readonly property int total: grid ? grid.baseCount + entries.length : 0
    property var saved: []        // saved slots, [] = after Sony's
    property var slots: []        // current slot per entry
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
    property QtObject home: null      // Home's Contents.qml (for "initialize icon display")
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
    // Follow the first tile's colour like Sony's delegates (it may be set after the tiles load)
    Repeater {
        model: tiles.grid && tiles.grid.list ? tiles.grid.list : null
        delegate: Item {
            objectName: "patchmanSonyTileColor"
            visible: false
            readonly property string tone: index === 0 && typeof back_color !== "undefined" && back_color ? String(back_color) : ""
            onToneChanged: if (tone) tiles.backColor = tone
            Component.onCompleted: if (tone) tiles.backColor = tone
        }
    }
    // Nearest parent with name (Home's Contents.qml)
    function find(name) {
        var p = tiles.parent
        while (p) {
            if (typeof p[name] === "function") return p
            p = p.parent
        }
        return null
    }

    ///////////
    // Slots //
    ///////////
    // Place wanted slots (pref) in n cells, in order, unset ones go last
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
    // Sony's "initialize icon display", move ours after Sony's again
    function reset() {
        saved = []
        layout()
        save()
    }

    /////////////////////
    // home-tiles.json //
    /////////////////////
    function parse(text) {
        try {
            var o = JSON.parse(text), out = []
            for (var i = 0; i < entries.length; i++) {
                var v = o[entries[i].key]
                // If a tile is not in the file, then put it after Sony's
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

    ///////////
    // Tiles //
    ///////////
    Repeater {
        model: tiles.grid && tiles.grid.baseCount > 0 ? tiles.entries : []
        delegate: Item {
            id: cell
            objectName: "patchmanNetTile_" + modelData.key
            readonly property int tileId: tiles.firstId + index
            readonly property int slot: index < tiles.slots.length ? tiles.slots[index] : tiles.grid.baseCount + index
            readonly property int page: Math.floor(slot / tiles.grid.iconCountPerPage)
            readonly property int inPage: slot % tiles.grid.iconCountPerPage
            // hidden while Sony's flying copy shows, pressed image while pressed
            readonly property bool lifted: tiles.grid.delegateCurrentId === tileId || tiles.grid.delegatePagingId === tileId
            readonly property bool pressed: !!tiles.grid.swipeArea && tiles.grid.swipeArea.pressedId === tileId
            visible: !lifted
            x: page * tiles.grid.width + (inPage % 2) * tiles.grid.cellWidth
            y: Math.floor(inPage / 2) * tiles.grid.cellHeight
            width: tiles.grid.cellWidth
            height: tiles.grid.cellHeight
            // While a tile moves, the others slide to their new cells (like Sony's)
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
