import QtQuick 2.3

// NW-ZX300 port r42 (owner's request): Sony's processing mark (stat_sys_processing_anim1-8.png, Sony's
// status icon while the library is updated) in the status bar's row of icons, right after the Wi-Fi
// mark (RightCluster.qml), instead of alone at the left of Sony's own row (0x5e7b36 no longer draws it).
// It shows:
// - while Sony shows it (its status icon model has a stat_sys_processing_anim frame): Sony's own
//   frame, at Sony's pace;
// - while the network player waits for the network (netplayd's `buffering`) or writes a song to keep
//   (`caching`: the one playing as it downloads, or the next ones fetched ahead): the same eight
//   frames, eight a second, only while the bar is visible.
// Nothing (and no room taken in the row) otherwise.
Image {
    id: mark
    objectName: "compactActivity"
    property var statusModel: null
    property var net: null                   // the cluster's NetState
    property string imagePath: "qrc:/assets/images/"
    property bool pollActive: true
    property string sonyFrame: ""            // Sony's frame while Sony shows the mark
    readonly property bool netBusy: !!net && net.installed && (net.buffering || net.caching)
    readonly property bool active: sonyFrame !== "" || netBusy
    property int frame: 1
    visible: active && status === Image.Ready
    width: visible ? implicitWidth : 0
    height: parent ? parent.height : 28
    fillMode: Image.Pad
    verticalAlignment: Image.AlignVCenter
    source: !active ? "" : imagePath + (sonyFrame !== "" ? sonyFrame : "stat_sys_processing_anim" + frame + ".png")
    Timer {
        interval: 125
        repeat: true
        running: mark.netBusy && mark.sonyFrame === "" && mark.pollActive
        onTriggered: mark.frame = mark.frame % 8 + 1
    }

    function rescan() {
        var f = ""
        for (var i = 0; i < icons.count; i++) {
            var it = icons.itemAt(i)
            if (it && it.processing) f = it.name
        }
        sonyFrame = f
    }
    Timer { id: rescanLater; interval: 0; onTriggered: mark.rescan() }
    Repeater {
        id: icons
        model: mark.statusModel
        onItemAdded: rescanLater.restart()
        onItemRemoved: rescanLater.restart()
        delegate: Item {
            width: 0; height: 0; visible: false
            readonly property string name: Number(QmlIntRole) === 1 && Number(ParamIntFrameSize) > 0 ? String(ParamAnimationImageRole) : ""
            readonly property bool processing: /^stat_sys_processing_anim[0-9]\.png$/.test(name)
            onNameChanged: rescanLater.restart()
        }
    }
}
