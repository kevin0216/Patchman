import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "DseeText.js" as Text

// Settings > Sound > Bluetooth sound effects checkbox row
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
