import QtQuick 2.3

// Sony's processing mark in the status bar after the Wi-Fi mark
Image {
    id: mark
    objectName: "compactActivity"
    property var statusModel: null
    property var net: null                   // cluster's NetState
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
