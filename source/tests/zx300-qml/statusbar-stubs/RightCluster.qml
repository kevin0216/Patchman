import QtQuick 2.3
// Stand-in for Patchman's top-bar cluster (ui/topbar/RightCluster.qml as the ZX300 patches it), r41
// (tst_dsee_badge.qml): only what Sony's status bar and the DSEE logo read from it: the network
// player's format, Sony's status icon model (statusModel: the Source Direct icon) and the play
// glyph's native icon. Its BatteryState (batteryModel) is there to show the logo does not use it.
Row {
    objectName: "compactStatusCluster"
    property var headerValues: null
    property string netFormat: ""
    property bool netHiRes: false
    property var statusModel: icons
    property var batteryModel: battery
    ListModel { id: icons }
    QtObject { id: battery; property bool screenOn: true; property int consumers: 1 }
    height: 28
    Item { objectName: "compactPlaybackGlyph"; property string nativeName: "stat_notify_audio_track_play.png"; width: 28; height: 28 }
    Rectangle { width: 160; height: 28; color: "#333333" }
}
