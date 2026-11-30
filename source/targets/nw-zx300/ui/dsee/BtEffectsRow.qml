import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "DseeText.js" as Text

// NW-ZX300 port r40: Settings > Sound > Bluetooth sound effects, one of Sony's own checkbox rows,
// after DSEE Ultimate. Loaded by one Loader line in the Settings screen (resource 0x649c14), as
// DseeRow.qml is. On (the default): Bluetooth goes through Sony's sound processing where Sony's
// effects allow it (the EQs, Vinyl Processor, Dynamic Normalizer, VPT; not DSEE or DC Phase, which
// restarted the player on Bluetooth); off: Sony's own Bluetooth path, without them. The switch is
// /data/sony-peq/runtime/bt-effects.txt, which libpm_dsee.so (native/dsee.cpp) in Sony's sound
// service watches.
SettingItemCheckbox {
    id: row
    objectName: "patchmanBtEffectsRow"
    title: Text.t(Text.BT_NAME) + viewstyle.empty_string
    description: Text.t(Text.BT_ROW) + viewstyle.empty_string
    checked: bt.on
    property var page: null
    property Item bt: DseeState { url: "file:///data/sony-peq/runtime/bt-effects.txt"; defaultOn: true }
    Component.onCompleted: bt.parent = row
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    onClicked: bt.set(!bt.on)
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: if (page) page.pressedYPosition(posY)
    onMovedYPosition: if (page) page.movingYPosition(posY)
}
