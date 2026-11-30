import QtQuick 2.3
import "DseeText.js" as Text

// NW-ZX300 port r40: whether Sony's output is Bluetooth, for the DSEE and DC Phase pages
// (BtUnavailable.qml) and the Sound Settings list (resource 0x66ee00, a Loader line): Sony's sound
// service runs neither DSEE nor DC Phase on Bluetooth. Read from Sony's status bar (`outputType`):
// the player window's header (cassetteMainWindow.cassettePlayerWindow.headerArea, as the Audio
// Path panel reads it), which is not in the settings screens' own item tree; otherwise an item
// with the status bar's properties (0x5fefd6) in the tree above this one. Looked for again every
// second while not found and visible.
Item {
    id: state
    // the player window's header, followed as Patchman's main window replaces its player window
    readonly property var playerHeader: typeof cassetteMainWindow !== "undefined" && cassetteMainWindow
                                        && cassetteMainWindow.cassettePlayerWindow
                                        && cassetteMainWindow.cassettePlayerWindow.headerArea
                                        && cassetteMainWindow.cassettePlayerWindow.headerArea.outputType !== undefined
                                        ? cassetteMainWindow.cassettePlayerWindow.headerArea : null
    property var foundBar: null         // the fallback: Sony's status bar in this item's tree
    readonly property var statusBar: playerHeader ? playerHeader : foundBar
    readonly property bool bluetooth: !!statusBar && statusBar.outputType === "Bluetooth"
    // the Sound Settings list's description for the two rows on Bluetooth
    readonly property string notSupported: Text.t(Text.BT_NOT_SUPPORTED) + viewstyle.empty_string
    function find() {
        if (statusBar) return true
        var top = state
        while (top.parent) top = top.parent
        var queue = [top]
        for (var n = 0; queue.length && n < 4000; n++) {
            var it = queue.shift()
            if (it.outputTypeText !== undefined && it.visibleBalanceIcon !== undefined) { foundBar = it; return true }
            var k = it.children
            for (var i = 0; k && i < k.length; i++) queue.push(k[i])
        }
        return false
    }
    Timer { interval: 1000; repeat: true; running: !state.statusBar && state.visible; onTriggered: state.find() }
    Component.onCompleted: find()
}
