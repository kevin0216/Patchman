import QtQuick 2.3

// Sony's Settings fade for our pages in Settings
Item {
    id: fade
    objectName: "patchmanSettingsFade"
    property Item screen: null          // Settings, Sony's screen item
    property Item blind: null           // Settings' blind states (Sony's "Invisible" and "FadeIn")
    property var controller: null       // Settings' controller (Sony's available / unavailable)
    property string faderUrl: "qrc:/framework/TransitFaderAnimation.qml"
    property var fader: null            // Sony's TransitFaderAnimation, made on first use
    property bool faderFailed: false
    property var loader: null           // page's Loader while it moves
    property bool closing: false
    property var before: null           // items Sony's transition moves (made whole at its end)
    property var after: null
    property bool away: false           // Sony leaving Settings, its blind is Sony's
    readonly property bool moving: loader !== null

    function attach(s, b, c) {
        screen = s
        blind = b
        controller = c
        cover.parent = s
    }

    Item { id: held; objectName: "patchmanSettingsHeld" }
    Rectangle {
        id: cover
        objectName: "patchmanSettingsCover"
        anchors.fill: parent
        z: 999
        color: viewstyle.bgcolor.D1                 // Sony's window under its screens
        opacity: 1 - held.opacity
        visible: opacity > 0
        MouseArea { anchors.fill: parent }          // Sony takes no touch while it moves either
    }

    function makeFader() {
        if (fader || faderFailed) return fader
        var c = Qt.createComponent(faderUrl)
        if (c.status !== Component.Ready) {
            console.log("[PatchmanSettings] Sony's transition unavailable: " + c.errorString())
            faderFailed = true
            return null
        }
        fader = c.createObject(fade)
        if (!fader) { faderFailed = true; return null }
        fader.effect = "fade"                       // Sony's default effect for its Settings screens
        fader.isSameWindow = true                   // one window: faderScreenAnim
        fader.runningChanged.connect(function () { if (!fader.running) fade.finish() })
        return fader
    }

    function open(l) {
        if (l.active) return
        if (moving) stop(false)
        l.active = true
        if (!l.item || !screen || !makeFader()) return
        run(l, false, screen, l.item)
    }
    function close(l) {
        if (!l.active) return
        if (moving) {
            if (loader === l && closing) return     // already going
            stop(false)
        }
        if (!l.item || !screen || !makeFader()) { l.active = false; return }
        held.opacity = 1
        run(l, true, l.item, held)
    }
    function run(l, out, b, a) {
        loader = l
        closing = out
        before = b
        after = a
        fader.beforeScreen = b
        fader.afterScreen = a
        fader.start()
        if (!fader.running) finish()                // nothing moved, jump to the end
    }
    // As FrameWork at transition end
    function finish() {
        var l = loader
        if (!l) return
        loader = null
        if (fader) { fader.beforeScreen = null; fader.afterScreen = null }
        if (before) before.opacity = 1
        if (after) after.opacity = 1
        before = null
        after = null
        if (!closing) return
        closing = false
        l.active = false
        if (blind && !away) { blind.state = "Invisible"; blind.state = "FadeIn" }
    }
    // Move cut short: jump to the end (Sony's fader has no stop)
    function stop(leaving) {
        away = leaving
        if (fader && fader.running) {
            var r = fader.resources
            for (var i = 0; i < r.length; i++)
                if (r[i].running === true && typeof r[i].complete === "function") r[i].complete()
        }
        finish()
        away = false
    }
    Connections {
        target: fade.controller
        ignoreUnknownSignals: true
        onUnavailable: fade.stop(true)              // Sony leaving Settings
    }
}
