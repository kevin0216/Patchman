import QtQuick 2.3
import "DseeText.js" as Text

// Whether Sony's output is Bluetooth
Item {
    id: state
    // player header, followed as the main window replaces its player window
    readonly property var playerHeader: typeof cassetteMainWindow !== "undefined" && cassetteMainWindow
                                        && cassetteMainWindow.cassettePlayerWindow
                                        && cassetteMainWindow.cassettePlayerWindow.headerArea
                                        && cassetteMainWindow.cassettePlayerWindow.headerArea.outputType !== undefined
                                        ? cassetteMainWindow.cassettePlayerWindow.headerArea : null
    property var foundBar: null         // fallback: Sony's status bar in this item's tree
    readonly property var statusBar: playerHeader ? playerHeader : foundBar
    readonly property bool bluetooth: !!statusBar && statusBar.outputType === "Bluetooth"
    // Sound Settings description for the two rows on Bluetooth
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
