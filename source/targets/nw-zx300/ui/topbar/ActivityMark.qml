import QtQuick 2.3

// NW-ZX300 port r42 (owner's request): Sony's processing mark (stat_sys_processing_anim1-8.png, Sony's
// status icon while the library is updated) in the status bar's row of icons (RightCluster.qml),
// instead of alone at the left of Sony's own row (0x5e7b36 no longer draws it). It shows Sony's own
// frame, at Sony's pace, while Sony's status icon model has one; nothing (and no room taken in the
// row) otherwise. (Nextman Lite: Sony's mark only; Nextman also turns it for its network player.)
Image {
    id: mark
    objectName: "compactActivity"
    property var statusModel: null
    property string imagePath: "qrc:/assets/images/"
    property string sonyFrame: ""            // Sony's frame while Sony shows the mark
    readonly property bool active: sonyFrame !== ""
    visible: active && status === Image.Ready
    width: visible ? implicitWidth : 0
    height: parent ? parent.height : 28
    fillMode: Image.Pad
    verticalAlignment: Image.AlignVCenter
    source: active ? imagePath + sonyFrame : ""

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
