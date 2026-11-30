import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "DseeText.js" as Text

// Settings > Sound > DSEE Ultimate checkbox row
SettingItemCheckbox {
    id: row
    objectName: "patchmanDseeRow"
    title: Text.NAME
    description: Text.t(Text.ROW) + viewstyle.empty_string
    checked: dsee.on
    property var page: null
    property Item dsee: DseeState {}
    // inside the screen, so state reads only while it's visible
    Component.onCompleted: dsee.parent = row
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    onClicked: dsee.set(!dsee.on)
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: if (page) page.pressedYPosition(posY)
    onMovedYPosition: if (page) page.movingYPosition(posY)
}
