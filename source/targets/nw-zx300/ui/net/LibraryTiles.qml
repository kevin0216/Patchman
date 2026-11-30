import QtQuick 2.3
import "qrc:/parts"

// NW-ZX300 port r16: two more tiles on the Home screen's library grid, after Sony's own (the
// grid's model is Sony's C++ list, so these are drawn beside it in the cells that follow):
// YouTube Music and the DLNA receiver. Loaded by the grid (qrc:/components/LibraryIcon.qml,
// 0x5f7d91), which counts them in its pages through `extraCount` and reports its own count in
// `baseCount`. Each tile is drawn as the grid draws Sony's: Sony's tile colour under a 220x88
// image with the icon cut out, the label to its right; the pressed image while pressed.
// A tap asks the Home screen (Contents.qml's openNetPanel) to open the page.
Item {
    id: tiles
    property var grid: null
    property string imageDir: "file:///system/vendor/sony-peq/ui/net/images/"
    readonly property var entries: [
        { key: "music", label: "YouTube Music", image: "net_music" },
        { key: "dlna", label: "DLNA", image: "net_receiver" }
    ]
    // Sony's tile colour, taken from its first tile (the theme sets it)
    property string backColor: "#ffffff"

    function attach(g) {
        grid = g
        grid.extraCount = entries.length
        grid.bindingOnListChanged()
        refreshColor()
    }
    function refreshColor() {
        if (!grid || !grid.list || grid.baseCount < 1) return
        var first = grid.list.get(0)
        if (first && first.back_color) backColor = first.back_color
    }
    Connections {
        target: tiles.grid
        ignoreUnknownSignals: true
        onBaseCountChanged: tiles.refreshColor()
    }
    function home() {
        var p = tiles.parent
        while (p) {
            if (typeof p.openNetPanel === "function") return p
            p = p.parent
        }
        return null
    }

    Repeater {
        model: tiles.grid && tiles.grid.baseCount > 0 ? tiles.entries : []
        delegate: Item {
            id: cell
            objectName: "patchmanNetTile_" + modelData.key
            readonly property int slot: tiles.grid.baseCount + index
            readonly property int page: Math.floor(slot / tiles.grid.iconCountPerPage)
            readonly property int inPage: slot % tiles.grid.iconCountPerPage
            x: page * tiles.grid.width + (inPage % 2) * tiles.grid.cellWidth
            y: Math.floor(inPage / 2) * tiles.grid.cellHeight
            width: tiles.grid.cellWidth
            height: tiles.grid.cellHeight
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
                source: tiles.imageDir + modelData.image + (area.pressed ? "_pressed.png" : "_normal.png")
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
                text: modelData.label
            }
            MouseArea {
                id: area
                anchors.fill: image
                // r41: a press during the grid's page snap stops it where it is (0x5f7d91's
                // stopSnap, as Sony's own cells do in loc.onPressed): this press reaches Flickable's
                // press filter in the same event, so a second swipe started on a tile carries on
                // from where the page stands instead of jumping back. The snap finishes on release,
                // or on cancel unless the grid took the drag (its onMovementEnded snaps then).
                property bool resnap: false
                onPressed: resnap = !!tiles.grid && typeof tiles.grid.stopSnap === "function" && tiles.grid.stopSnap()
                onReleased: if (resnap) { resnap = false; tiles.grid.snapTo(tiles.grid.pageIndex) }
                onCanceled: if (resnap) { resnap = false; if (!tiles.grid.moving) tiles.grid.snapTo(tiles.grid.pageIndex) }
                onClicked: {
                    var h = tiles.home()
                    if (h) h.openNetPanel(modelData.key)
                }
            }
        }
    }
}
