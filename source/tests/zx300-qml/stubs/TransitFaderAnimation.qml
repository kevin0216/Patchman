import QtQuick 2.3
// Stand-in for Sony's TransitFaderAnimation.qml
Item {
    id: base
    property QtObject beforeScreen
    property QtObject afterScreen
    property QtObject beforeWindow
    property QtObject afterWindow
    property bool running: false
    property string effect: "swipe"
    property bool isSameWindow: false
    readonly property int durationOfFade: 100
    visible: false
    function start() {
        visible = true
        running = false
        if (effect === "fade" && isSameWindow) screenFade.start()
    }
    onRunningChanged: if (!running) visible = false
    SequentialAnimation {
        id: screenFade
        PropertyAnimation { target: base.afterScreen; property: "opacity"; duration: 0; to: base.beforeScreen ? 1 - base.beforeScreen.opacity : 0 }
        PropertyAnimation { target: base.beforeScreen; property: "opacity"; duration: base.durationOfFade; easing.type: Easing.OutCirc; to: 0 }
        onRunningChanged: base.running = running
    }
}
