import QtQuick 2.3

// NW-ZX300 port r41: Patchman's pages in Sony's Settings (the Wi-Fi page, Sorting Options and
// Parametric EQ: Loaders in the Settings screen, resource 0x649c14, which loads this file once) open
// and close with Sony's own transition between its Settings screens, instead of appearing and
// vanishing at once.
//
// Sony's: its Settings screens (Settings, Device Settings, Bluetooth, …) are all screens of one
// window (SettingsWindow in /system/vendor/sony/bin/ScreenSettings.json), and the table's "effect"
// section has no entry for them, so a move between them (a row's action, or Back) takes its default
// effect, "fade". FrameWork (0x611889) then runs TransitFaderAnimation's same-window fade
// (qrc:/framework/TransitFaderAnimation.qml, 0x613474, faderScreenAnim): the screen arriving is held
// at opacity 0, the screen leaving fades to 0 over 100 ms (durationOfFade) with Easing.OutCirc, and
// when that ends FrameWork shows both whole again (the arriving one in front). Only then does Sony's
// C++ (ScreenTransitionController::FinishSwipe, then TransitSwipe) tell the screens they are
// unavailable and available, so Settings, shown again by Back, fades its list in from black with
// its own blind (200 ms OutCubic) after the fade.
//
// A page here cannot be a screen of Sony's (Sony's screens, their QML and view models come from its
// C++ tables), so Sony's transition component itself is driven, as FrameWork drives it:
//   open:  Settings is the screen leaving, the page the one arriving (held at 0 inside Settings);
//   close: the page is the screen leaving, over Settings held black (`held` takes Settings' place:
//          the page is inside Settings, so Settings itself cannot be held at 0; `cover` draws it, above
//          Settings' own parts, its title at z 11, and under the pages, at z 1000 and up); then
//          Settings is shown and its blind fades the list in, as when Sony shows Settings again.
// Without Sony's component (not loadable) a page opens and closes at once, as before.
Item {
    id: fade
    objectName: "patchmanSettingsFade"
    property Item screen: null          // Settings, Sony's screen item
    property Item blind: null           // Settings' blind states (Sony's "Invisible" and "FadeIn")
    property var controller: null       // Settings' controller (Sony's available / unavailable)
    property string faderUrl: "qrc:/framework/TransitFaderAnimation.qml"
    property var fader: null            // Sony's TransitFaderAnimation, made on first use
    property bool faderFailed: false
    property var loader: null           // the page's Loader while it moves
    property bool closing: false
    property var before: null           // the items Sony's transition moves (made whole at its end)
    property var after: null
    property bool away: false           // (Sony leaving Settings: its blind is Sony's)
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
        color: viewstyle.bgcolor.D1                 // (Sony's window under its screens)
        opacity: 1 - held.opacity
        visible: opacity > 0
        MouseArea { anchors.fill: parent }          // (Sony takes no touch while it moves either)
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
        fader.effect = "fade"                       // (Sony's default effect: its Settings screens)
        fader.isSameWindow = true                   // (one window: faderScreenAnim)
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
            if (loader === l && closing) return     // (already going)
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
        if (!fader.running) finish()                // (nothing moved: where it was going at once)
    }
    // as FrameWork when Sony's transition ends: both whole again; a page closed goes, and Settings is
    // shown again (its blind, Sony's "Invisible" then "FadeIn", unless Sony is leaving it: `away`)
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
    // a move cut short (another one, or Sony leaving Settings): at once where it was going. Sony's
    // component has no stop of its own: its running animation is completed.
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
        onUnavailable: fade.stop(true)              // (Sony leaving Settings)
    }
}
