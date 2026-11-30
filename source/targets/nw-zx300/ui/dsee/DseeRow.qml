import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "DseeText.js" as Text

// NW-ZX300 port: Settings > Sound > DSEE Ultimate (r36), one of Sony's own checkbox rows, after
// Sound Settings. Loaded by one Loader line in the Settings screen (resource 0x649c14), which calls
// attach() with the screen so the row takes part in its edge (overscroll) handling. While on,
// Sony's DSEE HX switch runs the NW-ZX500's DSEE AI engine (ui/dsee/DseePage.qml relabels it).
// Name and description are the NW-ZX500's own (DseeText.js).
SettingItemCheckbox {
    id: row
    objectName: "patchmanDseeRow"
    title: Text.NAME
    description: Text.t(Text.ROW) + viewstyle.empty_string
    checked: dsee.on
    property var page: null
    property Item dsee: DseeState {}
    // Inside the screen, so the state reads only while the screen is visible (r37).
    Component.onCompleted: dsee.parent = row
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    onClicked: dsee.set(!dsee.on)
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: if (page) page.pressedYPosition(posY)
    onMovedYPosition: if (page) page.movingYPosition(posY)
}
