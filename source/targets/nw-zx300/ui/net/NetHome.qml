import QtQuick 2.3
import "../wifi"
import "NetText.js" as Tn

// NW-ZX300 port r16: the network player's host on the Home screen (qrc:/sid_0901_library/
// Contents.qml, 0x633519, loads it once). It
//   * opens the YouTube Music and DLNA pages (MusicPanel.qml, ReceiverPanel.qml) when a Home tile
//     is tapped (LibraryTiles.qml calls Contents' openNetPanel), from under the top bar to Sony's
//     navigation bar, so Sony's Back, Now Playing and Library buttons keep working; Back closes
//     the page's keyboard, its inner page, then the page;
//   * shares the headphone output with Sony's player: when netplayd is about to take it (its
//     state's `want` goes up) and Sony's player is playing, Sony's play button is pressed (the
//     same signal Sony's own button sends, a pause); when Sony's player starts while the network
//     player plays, netplayd lets the output go.
// r24: Sony's navigation bar (drawn in C++, configured by each screen) shows Back grey on Home;
// while a page is open, Sony's own enabled Back image is drawn over it. The page slides in (r45:
// Sony's own transition, pageIn).
// r25: the page sits in Sony's main window between its screens and its popup, dialog and overlay
// layers (qrc:/framework/Dialog.qml), so Sony's Options menu and other dialogs open over the
// page as over Sony's own screens (r24 hid the page meanwhile); while a dialog is open the
// catchers over Sony's buttons stand aside. Sony's go-to-player button opens the network player's
// Now Playing on any screen, whenever the player played last was the network player.
// r39: as on Sony's own screens, the go-to-player button is greyed while the network player's
// Now Playing is in front, and the Library button (grey on Home) is enabled while a page is open
// over Home: it closes the page, back to Home.
// r42: the YouTube Music page compiled in the background after start-up (warm), so its first open
// only makes it; with /data/sony-peq/runtime/net-debug, net-diag.txt has the open's timings.
// r45 (owner's request): a page (YouTube Music, DLNA, Card emulator) opens and closes with Sony's
// own transition between its screens instead of r16's slide from the right (pageIn, fadeToHome).
Item {
    id: home
    objectName: "patchmanNetHome"
    property var contents: null
    property var playerWindow: null
    property var panel: null
    property string panelKey: ""
    property string uiDir: "file:///system/vendor/sony-peq/ui/net/"
    // (r39: not while its picture stands in Sony's grid: Sony's screens are what is on screen)
    // (r39: nor while it fades away to Home: Library)
    readonly property bool isOpen: panel !== null && panel.visible && !standing && !leaving

    NetState { id: net }
    property alias netState: net

    // ---- the player window and Sony's controls -----------------------------------------------
    function findWindow() {
        if (typeof cassetteMainWindow !== "undefined" && cassetteMainWindow && cassetteMainWindow.cassettePlayerWindow)
            return cassetteMainWindow.cassettePlayerWindow
        var p = home.parent
        while (p) {
            if (p.basicPlayerControls !== undefined) return p
            p = p.parent
        }
        return null
    }
    function findChild(item, test, depth) {
        if (!item || depth > 6) return null
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (test(c)) return c
            var r = findChild(c, test, depth + 1)
            if (r) return r
        }
        return null
    }
    function sonyControls() {
        var w = liveWindow || findWindow()
        return findChild(w, function (c) { return typeof c.playButtonClicked === "function" && c.playState !== undefined }, 0)
    }
    function isNavigationBar(c) {
        return typeof c.library === "function" && typeof c.play === "function" && c.properties !== undefined
    }
    // Sony's navigation bar on the player window (the hand-off's, and the tests')
    function navigationBar() {
        var w = liveWindow || findWindow()
        return findChild(w, isNavigationBar, 0)
    }
    // The navigation bar on screen now, whichever screen shows it (r25): the lowest visible one
    // under Sony's main window; invisible branches are skipped.
    // r41: the walk visited every visible item of Sony's (up to five grid screens), 100-350 ms on the
    // GUI thread: one walk serves a whole placement pass (beginNavPass .. endNavPass), and a call
    // outside a pass walks again. In Sony's swipe grid it enters only the screen on screen: Sony's
    // NavigationBars are on its windows, popups and dialogs (no grid screen has one), and the
    // screens the grid keeps beside it were most of the walk.
    property int navWalks: 0             // (tests, diag)
    property int navWalkItems: 0         // (the last walk's items and time: diag)
    property int navWalkMs: 0
    property int navPassDepth: 0
    property var navMemo: null
    property bool navMemoSet: false
    function forgetNav() { navMemo = null; navMemoSet = false }
    function beginNavPass() { navPassDepth++; forgetNav() }
    function endNavPass() { if (--navPassDepth <= 0) { navPassDepth = 0; forgetNav() } }
    function currentNavigationBar() {
        if (navPassDepth > 0 && navMemoSet) return navMemo
        var best = null, bestY = -1, items = 0
        var p0 = panel, p1 = backCatcher, p2 = playerCatcher, p3 = libraryCatcher, p4 = optionCatcher
        // r41: Sony's popups are drawn over the catchers (pageHost): a popup's own bar (the volume
        // popup's) is never a catcher's to take
        var root = sonyMain() || windowRoot(), p5 = popupLayer(root)
        var grid = findGrid(), cell = currentCell()
        if (cell && cell.children === undefined) cell = null            // (not a screen: all of the grid, as before)
        var walk = function (item, depth) {
            if (!item || depth > 12 || !item.visible || item.opacity === 0) return
            items++
            if (item !== p0 && isNavigationBar(item)) {
                var g = item.mapToItem(null, 0, 0)
                if (item.height > 0 && g.y > bestY) { best = item; bestY = g.y }
                return
            }
            if (item === grid && cell) { walk(cell, depth + 2); return }     // (gridArea > Loader > screen)
            var k = item.children           // (read once: each read makes a new list)
            for (var i = 0, n = k.length; i < n; i++) {
                var c = k[i]
                if (c === p0 || c === p1 || c === p2 || c === p3 || c === p4 || c === p5) continue
                walk(c, depth + 1)
            }
        }
        navWalks++
        var t0 = Date.now()
        walk(root, 0)
        navWalkMs = Date.now() - t0
        navWalkItems = items
        var nav = best || navigationBar()
        noteNav(nav)
        if (navPassDepth > 0) { navMemo = nav; navMemoSet = true }
        return nav
    }
    // r41: the bar the last walk found and where it was, for the 1.5 s check (checkPlacement); never
    // handed to a pass
    property var lastNav: null
    property bool lastNavFound: false
    property bool lastNavShown: false
    property real lastNavX: 0
    property real lastNavY: 0
    property real lastNavH: 0
    function noteNav(nav) {
        lastNav = nav
        lastNavFound = !!nav
        if (!nav) return
        var g = nav.mapToItem(null, 0, 0)
        lastNavShown = nav.visible && nav.opacity !== 0
        lastNavX = g.x
        lastNavY = g.y
        lastNavH = nav.height
    }
    // the bar the last walk found has gone, been hidden, moved or changed height
    function navChanged() {
        if (!lastNavFound) return false     // (none found then: the slow full pass looks again)
        var n = lastNav
        if (!n || !n.parent) return true
        var g = n.mapToItem(null, 0, 0)
        return (n.visible && n.opacity !== 0) !== lastNavShown || g.x !== lastNavX || g.y !== lastNavY || n.height !== lastNavH
    }
    // Sony's current player window, looked up live (r18): when Home first loads, the window in
    // place is Sony's hidden InitialWindow, so a window kept from then has no controls in it.
    property var windowOverride: null   // tests
    readonly property var liveWindow: windowOverride ? windowOverride
        : pickWindow(typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassettePlayerWindow : null)
    // a window without Sony's player controls: Sony's "Player" window instead (as FrameWork's
    // cassette code does)
    function pickWindow(w) {
        if (w && w.basicPlayerControls !== undefined) return w
        try { if (typeof windowArea !== "undefined" && windowArea.cache["Player"]) return windowArea.cache["Player"] } catch (e) { }
        return w
    }
    // r40: Wi-Fi and Bluetooth share the ZX300's 2.4 GHz radio: while Bluetooth is Sony's audio
    // output, Patchman's Wi-Fi daemon moves to the network's 5 GHz access point (native/wifid.c,
    // its "bluetooth" verb in its own command file, cmd.9; the Wi-Fi panel uses cmd.0 to cmd.7).
    // Told on every change, and again every 30 s while Bluetooth is on (wifid may start later).
    property string wifiCommandUrl: "file:///tmp/patchman-wifi/ui/cmd.9"
    readonly property bool bluetoothOut: !!liveWindow && !!liveWindow.headerArea && liveWindow.headerArea.outputType === "Bluetooth"
    onBluetoothOutChanged: tellWifi()
    function tellWifi() {
        var x = new XMLHttpRequest()
        x.open("PUT", wifiCommandUrl)
        x.send("bluetooth\n" + (bluetoothOut ? "1" : "0") + "\n")
    }
    Timer { interval: 30000; repeat: true; running: home.bluetoothOut; onTriggered: home.tellWifi() }
    // r43: the network changing while the page waits (the owner: "if the network changes while it's
    // in the background, it should refresh the whole page and netplayd, otherwise it might go into
    // deadlock"). Watched once a page has been made: Wi-Fi as wifid writes it (wifiKey: connected or
    // not, which network, which address; another access point of the same network, roaming, changes
    // none of them) and netplayd's own view (NetState.netEpoch: another network, address or gateway,
    // or the network back after a long outage; NetState.run: netplayd started again, and the page's
    // rows name pages it no longer has). A change counts once it has held for netSettle (a moment
    // without Wi-Fi, or a reading caught half-way, does not). Then, with Wi-Fi connected: netplayd is
    // told ("netchange": what waits on the old network is ended and asked again on the new one) when
    // Wi-Fi changed, and the page reads itself again, at once while it is shown, otherwise when it is
    // next shown (MusicPanel.networkChanged).
    property string wifiStateUrl: "file:///tmp/patchman-wifi/ui/wifi.json"   // (tests)
    property int wifiInterval: 3000       // (tests: shorter)
    WifiState { id: netWifi; active: home.panel !== null; stateUrl: home.wifiStateUrl; interval: home.wifiInterval }
    readonly property string wifiKey: !netWifi.installed ? ""
        : netWifi.connected ? "c|" + (netWifi.hex !== "" ? netWifi.hex : netWifi.ssid) + "|" + netWifi.ip : "d"
    property int netSettle: 4000          // (tests: shorter)
    // (the page read again once for one change: netplayd's netEpoch moves a moment after wifi.json, or
    // after the netchange the page sent, and is not a change of its own within netQuiet)
    property int netQuiet: 10000
    property real netReadAt: 0
    property var netSeen: null            // {wifi, epoch, run}: as last taken
    property int netChanges: 0            // (tests, diag)
    onWifiKeyChanged: netSettling.restart()
    Connections {
        target: net
        onNetEpochChanged: netSettling.restart()
        onRunChanged: netSettling.restart()
    }
    Timer { id: netSettling; interval: home.netSettle; onTriggered: home.networkCheck() }
    function networkCheck() {
        var now = { wifi: wifiKey, epoch: net.netEpoch, run: net.run }
        var was = netSeen
        netSeen = now
        if (!was) return                  // (the first look: where it starts)
        // ("" : no reading yet, or no wifid: nothing to compare)
        var wifiMoved = was.wifi !== "" && now.wifi !== "" && now.wifi !== was.wifi
        var netMoved = was.run !== "" && now.run === was.run && now.epoch !== was.epoch
        var restarted = was.run !== "" && now.run !== "" && now.run !== was.run
        if (!wifiMoved && !netMoved && !restarted) return
        netChanges++
        if (now.wifi === "d") return      // (read again once it is connected: a change too)
        if (wifiMoved && net.installed) net.netChange()
        if (!wifiMoved && !restarted && Date.now() - netReadAt < netQuiet) return
        netReadAt = Date.now()
        diagLine("network changed" + (wifiMoved ? " (Wi-Fi)" : "") + (netMoved ? " (netplayd)" : "") + (restarted ? " (netplayd started again)" : "")
             + (panel && panel.visible ? ": the page read again" : ": the page read again when shown"))
        if (panel && typeof panel.networkChanged === "function") panel.networkChanged()
    }
    readonly property bool sonyPlaying: liveWindow && liveWindow.basicPlayerControls ? !!liveWindow.basicPlayerControls["playState"] : false

    function attach(c) {
        contents = c
    }

    // Which player played last, Sony's or the network player ("sony" / "net"): Sony's
    // go-to-player button goes to the one that did (r25). r41: netplayd's own `owner` when it
    // publishes one (NetState.owner); lastSource is the guess for an older netplayd
    property string lastSource: ""
    readonly property string playedLast: net.owner !== "" ? net.owner : lastSource
    // Sony's player started: the network player lets the output go (it would otherwise hold it).
    onSonyPlayingChanged: {
        if (sonyPlaying) {
            lastSource = "sony"
            net.sonyTookOver()              // (r41: "yield" if it plays, as before; else "sony")
        }
        placePlayerCatcher()
    }
    // netplayd is about to open the output: pause Sony's player first.
    property int lastWant: -1
    Connections {
        target: net
        onWantChanged: {
            if (home.lastWant >= 0 && net.want !== home.lastWant && home.sonyPlaying) {
                var c = home.sonyControls()
                if (c && c.playState) c.playButtonClicked()
            }
            home.lastWant = net.want
        }
        onPlayingChanged: if (net.playing) home.lastSource = "net"
    }

    // ---- where the page goes ------------------------------------------------------------------
    function windowRoot() {
        var root = home
        while (root.parent) root = root.parent
        return root
    }
    function isDialogLayer(c) {
        return c && c.source !== undefined && String(c.source).indexOf("framework/Dialog.qml") >= 0
    }
    // Sony's main window (qrc:/framework/…): the item holding its screens and, after them, its
    // popups, its dialog layer (Dialog.qml) and its overlay. Found from Home upwards.
    function sonyMain() {
        var p = home.parent
        while (p) {
            for (var i = 0; i < p.children.length; i++) if (isDialogLayer(p.children[i])) return p
            p = p.parent
        }
        return null
    }
    // r41: Sony's popup layer (FrameWork's popupParent: a Repeater of the popups in ScreenSettings.json's
    // "view" list, VolumePopup among them), before the dialog layer in Sony's main window `m`; null
    // if there is none
    function isPopupLayer(c) {
        var k = c ? c.children : []
        for (var i = 0; i < k.length; i++) if (typeof k[i].itemAt === "function" && typeof k[i].doAction === "function") return true
        return false
    }
    function popupLayer(m) {
        var k = m ? m.children : [], at = -1
        for (var i = 0; i < k.length; i++) if (isDialogLayer(k[i])) { at = i; break }
        for (var j = at - 1; j >= 0; j--) if (isPopupLayer(k[j])) return k[j]
        return null
    }
    // The page and the catchers go on Sony's main window at z 1; Sony's popup, dialog and overlay
    // layers (z 0, stacked by order) are put at z 2, keeping their order, so they stay above.
    // r41: from the popup layer on. r25 began at the item before the dialog layer, which is Sony's
    // TransitFaderAnimation (FrameWork 0x611889: popupParent, faderAnim, Dialog, Overlay, touchMask),
    // so the popups stayed at z 0 under the page: Sony's volume popup (the volume keys) was drawn
    // under the YouTube Music and DLNA pages and Now Playing.
    function pageHost() {
        var m = sonyMain()
        if (!m) return windowRoot()
        var k = m.children, at = -1, from = -1
        for (var i = 0; i < k.length; i++) if (isDialogLayer(k[i])) { at = i; break }
        var popups = popupLayer(m)
        for (var p = 0; popups && p < k.length; p++) if (k[p] === popups) { from = p; break }
        if (from < 0) from = Math.max(0, at - 1)
        for (var j = from; at >= 0 && j < k.length; j++) {
            var c = k[j]
            if (c === panel || c === backCatcher || c === playerCatcher || c === libraryCatcher || c === optionCatcher) continue
            if (c.z < 2) c.z = 2
        }
        return m
    }

    // ---- leaving the screen, and Back -------------------------------------------------------
    // The page closes whenever Sony leaves the screen it was opened on (Now Playing, Library, a
    // Settings choice, or Sony's own Back). While it is open, a touch area over Sony's Back button
    // takes Back for the page: up a level, then closed.
    property var screenControllerOverride: null   // tests
    readonly property var sc: screenControllerOverride ? screenControllerOverride
        : (typeof screenController !== "undefined" ? screenController : null)
    property string openedOn: ""
    Connections {
        target: home.sc
        ignoreUnknownSignals: true
        onScreenIDChanged: { home.forgetNav(); home.readHome(); home.leaveIfAway(); placeLater.restart() }
        onUpdateScreen: { home.forgetNav(); home.readHome(); home.leaveIfAway(); placeLater.restart() }
    }
    function leaveIfAway() {
        if (soundStage !== "" && sc) soundStep(String(sc.screenID))
        if (sonySettingsWanted && sc) sonySettingsStep(String(sc.screenID))
        if (isOpen && sc && String(sc.screenID) !== openedOn && !soundCovering) closePanel()
    }
    // ---- r39: Sony's sound settings, and Now Playing in Sony's player screen's place ----------
    // Sony's screens move by named actions (screenController.DoAction) in the table
    // /system/vendor/sony/bin/ScreenSettings.json. Its sound settings are the sound effect last used
    // (6- or 10-band EQ, Tone, VPT, DSEE HX, DC Phase, Dynamic Normalizer, Vinyl: "…FromPlayer"),
    // reached only from its player screen by SwipeUp, or by dragging that screen up (the others
    // beside it, Sony's mini player under it); SwipeDown, or a drag down, goes back. From Home,
    // SwipeUp goes to the player screen.
    //
    // The page takes the player screen's place in those slides: its picture (a ShaderEffectSource of
    // the page) is put into the player screen's item in Sony's grid, where the page is on screen.
    // Sony animates its grid with a YAnimator, on the render thread (gridArea.y itself changes only
    // at the end), so a picture drawn anywhere else could not follow; in the screen's item it moves
    // with Sony's slide frame by frame, and Sony's screens over it (the effect is drawn over the
    // player screen; its screen area is 536 px, not 706) cover it as they cover the player screen.
    // Meanwhile the page itself is hidden (hideSource) ("standing").
    //
    // While Now Playing is in front, Sony waits on its player screen under the page (SwipeUp from
    // Home, NowPlaying from elsewhere, half a second after Now Playing comes; SwipeDown back when it
    // goes), so its effect is always right under it: Now Playing dragged up moves Sony's grid with
    // the finger (the picture in the player screen, the effect coming up under it), and let go far
    // enough (a quarter, or flicked) Sony's own slide finishes it (SwipeUp, from where the grid is);
    // short of it, it slides back. Options ▸ Sound settings is Sony's slide at once. Back on the effect
    // (Sony's Back or go-to-player button: SwipeDown; or the effect dragged down) brings the page down
    // in the player screen, where it is the page again. A swipe up on Home while the network player
    // has the output brings Now Playing up the same way. (r39 first faded; before that a picture over
    // Sony's screens followed gridArea.y, which stopped mid-air; Sony went to its player screen only
    // while the Options menu was open.)
    readonly property var playerScreens: ["MusicPlayer", "MusicPlayerSpectrum", "MusicPlayerLevelMeter",
                                          "MusicPlayerDigitalLevelMeter", "SensMePlayer"]
    function isPlayerScreen(id) { return playerScreens.indexOf(id) >= 0 }
    function isEffectScreen(id) { return /FromPlayer$/.test(id) }
    // "" | "prep" (to Sony's player screen under Now Playing) | "ready" (there) | "unprep" (Now
    // Playing gone: back under the page) | "drag" (Now Playing dragged up: the grid with the finger)
    // | "effect" (Sony's slide up, the picture in the player screen) | "shown" (the effect on screen) |
    // "back" (Back on it: SwipeDown) | "up" (Home swiped up: the picture coming up) | r41: "sony"
    // (Now Playing fading out over Sony's player screen: toSonyPlayer)
    property string soundStage: ""
    property string soundKey: ""        // the page (music, dlna)
    property string soundFrom: ""       // the screen the page is on, for Sony (where it goes back to)
    property string soundSeen: ""       // a change is told twice (screenIDChanged, updateScreen): once
    property bool wantSound: false      // Sound settings asked before Sony reached its player screen
    // while Sony is under it the page stays up (not closed for leaving its screen)
    readonly property bool soundCovering: soundStage !== "" && soundStage !== "shown"
    // Sony moving under the page (its buttons Sony's meanwhile)
    readonly property bool soundMoving: soundCovering && soundStage !== "ready"
    property var screenActionOverride: null   // tests (a QML object cannot have Sony's DoAction)
    function screenAction(name) {
        if (screenActionOverride) { screenActionOverride(name); return true }
        if (!sc || typeof sc.DoAction !== "function") return false
        sc.DoAction(name)
        return true
    }

    // -- the page's picture in Sony's grid
    property bool standing: false
    property var picture: null
    property var swipeGrid: null
    Component {
        id: pictureComponent
        // (a still of the page, taken as it goes in and again as Sony starts a slide: drawn live it
        // cost the page's drawing twice over while it waited in Sony's grid). `on`, not `visible`,
        // keeps the page hidden: `visible` also goes false when Sony hides the screen it is in (its
        // settings window hides its player screen), and the page then showed over Sony's settings.
        ShaderEffectSource {
            property var page: null
            property bool on: false
            visible: on
            sourceItem: on ? page : null
            hideSource: on
            live: false
        }
    }
    function findGrid() {
        if (swipeGrid && swipeGrid.cache) return swipeGrid
        // in Sony's main window (with its dialog layers), not in the player window
        var w = sonyMain() || windowRoot()
        swipeGrid = findChild(w, function (c) { return c.deployScreen !== undefined && c.cache !== undefined && c.baseY !== undefined }, 0)
        return swipeGrid
    }
    // the page's picture into Sony's screen `screen`, where the page is on screen; the page hidden
    // (and its touches off, unless a finger on it is dragging: `keepTouch`)
    function standIn(screen, keepTouch) {
        hideWaiting(false)
        var g = findGrid()
        var cell = g && g.cache ? g.cache[screen] : null
        if (!g || !cell || !panel) { diag("sound settings: no grid" + (g ? " cell for " + screen : "")); return false }
        if (!picture) picture = pictureComponent.createObject(home)
        if (!picture) return false
        var area = g.parent ? g.parent.mapToItem(panel.parent, 0, 0) : { x: 0, y: 0 }
        picture.parent = cell
        picture.x = panel.x - area.x
        picture.y = panel.y - area.y
        picture.width = panel.width
        picture.height = panel.height
        picture.z = 10000
        picture.page = panel
        standing = true                 // (isOpen false: Sony's screens are what is on screen)
        panel.visible = true
        if (!keepTouch) panel.enabled = false
        picture.on = true
        picture.scheduleUpdate()
        hideCatchers()
        return true
    }
    // the picture out of Sony's grid: the page itself again, in front, or closed
    function standDown(show) {
        if (picture) { picture.on = false; picture.page = null; picture.parent = home }
        if (!standing) return
        standing = false
        if (!panel) return
        if (show) {
            openPanel(soundKey, true)
            if (soundFrom !== "") openedOn = soundFrom   // (the page's screen: where Sony goes back to)
            panel.enabled = true
        } else {
            panel.visible = false
            panel.enabled = true
            closePanel()
        }
    }

    // -- Sony on its player screen while Now Playing is in front
    // Meanwhile that screen is not drawn (it is under the page; its picture or the page is what is
    // seen): with Sony's Digital Level Meter screen there the player grew sluggish. Shown again before
    // Sony moves (any other stage), and by Sony's own layout after a transition.
    property var waitingCell: null
    onSoundStageChanged: { forgetNav(); hideWaiting(soundStage === "ready") }
    function hideWaiting(hide) {
        if (waitingCell && (!hide || waitingCell !== currentCell())) { waitingCell.visible = true; waitingCell = null }
        if (!hide) return
        var c = currentCell()
        if (c && c.visible) { c.visible = false; waitingCell = c }
    }
    function currentCell() {
        var g = findGrid()
        return g && g.cache && sc ? g.cache[String(sc.screenID)] || null : null
    }
    property bool prepGaveUp: false     // Sony did not go (nothing to play): not again until Now Playing comes again
    onNowShownChanged: {
        placePlayerCatcher()
        if (nowShown && !standing) prepGaveUp = false
        if (nowShown) { unprepLater.stop(); if (soundStage === "" || soundStage === "unprep") prepLater.restart() }
        else { prepLater.stop(); if (soundStage === "prep" || soundStage === "ready") unprepLater.restart() }
    }
    Timer { id: prepLater; interval: 500; onTriggered: home.soundPrep() }
    function soundPrep() {
        prepLater.stop()
        if (soundStage === "unprep") { soundStage = isPlayerScreen(screenNow) ? "ready" : "prep"; soundGuard.restart(); return }
        if (soundStage !== "" || !nowShown || dialogUp || prepGaveUp) return
        readHome()
        var screen = screenNow
        if (screen === "" || isEffectScreen(screen)) return
        soundKey = panelKey
        soundFrom = screen
        soundSeen = screen
        wantSound = false
        if (isPlayerScreen(screen)) { soundStage = "ready"; return }
        soundStage = "prep"
        if (!screenAction(screen === "MusicPlayerTop" ? "SwipeUp" : "NowPlaying")) { soundStage = ""; return }
        soundGuard.restart()
    }
    Timer {
        id: unprepLater
        interval: 80
        onTriggered: {
            if ((home.soundStage !== "prep" && home.soundStage !== "ready") || home.wantSound || home.nowShown) return
            var there = home.soundStage === "ready"
            home.soundStage = "unprep"
            if (there) home.soundLater(home.screenNow, "SwipeDown")
            soundGuard.restart()
        }
    }
    function soundMenu(open) { }        // (the menu no longer moves Sony: Now Playing does)
    // Options ▸ Sound settings
    function openSoundSettings() {
        unprepLater.stop()
        if (soundStage === "ready") { soundGo(); return }
        if (soundStage === "prep") { wantSound = true; return }
        if (soundStage !== "" || !isOpen) { diag("sound settings: not now (" + soundStage + ")"); return }
        soundPrep()
        if (soundStage === "ready") soundGo()
        else if (soundStage === "prep") wantSound = true
        else diag("sound settings: not from " + screenNow)
    }
    // Sony on its player screen under the page: the page's picture there, and Sony's slide
    function soundGo() {
        wantSound = false
        readHome()
        if (!standIn(screenNow, false)) { soundDone(screenNow); return }
        soundStage = "effect"
        if (!screenAction("SwipeUp")) { standDown(true); soundStage = "ready"; return }
        diag("sound settings from " + soundFrom)
        soundGuard.restart()
    }

    // -- Now Playing dragged up: Sony's grid with the finger
    function soundDrag(lift) {
        if (soundStage === "") { soundPrep(); return }          // (not there yet: on release)
        if (soundStage === "ready") {
            readHome()
            if (!standIn(screenNow, true)) return
            soundStage = "drag"
        }
        if (soundStage !== "drag") return
        var g = findGrid()
        var h = g && g.parent ? g.parent.height : 706
        g.y = g.baseY - Math.max(0, Math.min(h, lift))
    }
    function soundDragEnd(lift, speed) {
        var g = findGrid()
        var h = g && g.parent ? g.parent.height : 706
        var far = lift > h / 4 || (lift > 30 && speed > 0.5)
        if (soundStage !== "drag") {
            if (far && (soundStage === "prep" || soundStage === "ready")) openSoundSettings()
            return
        }
        if (panel) panel.enabled = false
        if (far) {
            soundStage = "effect"
            screenAction("SwipeUp")                     // Sony's slide, from where the grid is
            diag("sound settings dragged from " + soundFrom)
            soundGuard.restart()
        } else {
            dragBack.target = g
            dragBack.from = g.y
            dragBack.to = g.baseY
            dragBack.duration = Math.max(60, Math.min(220, Math.abs(g.y - g.baseY) / 2))
            dragBack.start()
        }
    }
    NumberAnimation {
        id: dragBack
        property: "y"
        easing.type: Easing.OutCubic
        onRunningChanged: if (!running && home.soundStage === "drag") { home.forgetNav(); home.standDown(true); home.soundStage = "ready"; placeLater.restart() }
    }

    // Options ▸ Settings (Sony's): from Sony's player screen under Now Playing (SettingTop; there is no
    // way to them from an effect but back to the player screen first), the page's picture in it, so
    // Sony's transition takes it away and Sony's Back from its settings brings it back
    property bool wantSettings: false
    function openSystemSettings() {
        unprepLater.stop()
        if (soundStage === "shown") { wantSettings = true; soundBack(); return }
        if (soundStage === "prep") { wantSettings = true; return }
        if (soundStage === "") {
            soundPrep()
            if (soundStage === "prep") { wantSettings = true; return }
        }
        if (soundStage !== "ready") { diag("settings: not now (" + soundStage + ")"); return }
        settingsGo()
    }
    function settingsGo() {
        wantSettings = false
        readHome()
        if (!standIn(screenNow, false)) return
        soundStage = "settings"
        if (!screenAction("SettingTop")) { standDown(true); soundStage = "ready"; return }
        diag("settings from " + soundFrom)
        soundGuard.restart()
    }
    // Sony's Back or go-to-player button on the effect: Sony's slide down
    function soundBack() {
        if (soundStage !== "shown") return
        soundStage = "back"
        screenAction("SwipeDown")
        soundGuard.restart()
    }
    function soundStep(screen) {
        if (screen === soundSeen) return
        soundSeen = screen
        var player = isPlayerScreen(screen), effect = isEffectScreen(screen)
        if (soundStage === "prep" && player) {
            soundGuard.stop()
            soundStage = "ready"
            if (wantSettings) soundLater(screen, "settings")
            else if (wantSound) soundLater(screen, "go")
            else if (wantSony) soundLater(screen, "sony")      // r41
            else if (!nowShown) unprepLater.restart()
        } else if (soundStage === "library" && !player && !effect) {
            // (Library: Sony's slide down done) the page goes
            soundGuard.stop()
            soundStage = ""
            standDown(false)
            openedOn = screen
            placeLater.restart()
        } else if (soundStage === "settings" && player) {
            // back from Sony's settings: Now Playing again (r40: or the page, Sony then back to Home
            // under it, as after Now Playing: Back and Library on the page are Home's again)
            soundGuard.stop()
            standDown(true)
            soundStage = "ready"
            placeLater.restart()
            if (!nowShown) unprepLater.restart()
        } else if (soundStage === "settings" && screen === "MusicPlayerTop") {
            soundGuard.stop()                           // (Library from Sony's settings: the page goes)
            soundStage = ""
            standDown(false)
            placeLater.restart()
        } else if (soundStage === "settings") {
            soundGuard.stop()                           // Sony's settings screens
        } else if (soundStage === "unprep" && player) {
            soundLater(screen, "SwipeDown")             // (arrived on the way back)
            soundGuard.restart()
        } else if (soundStage === "unprep" && !effect) {
            soundDone(screen)
        } else if ((soundStage === "effect" || soundStage === "shown") && effect) {
            soundStage = "shown"                        // the effect (or the next one, swiped to)
            soundGuard.stop()
            readHome()
            attachMiniBars()
            placeLater.restart()
        } else if ((soundStage === "shown" || soundStage === "back" || soundStage === "up") && player && wantSettings) {
            // on the way to Sony's settings from an effect: on, the picture still in the player screen
            soundStage = "settings"
            wantSettings = false
            soundLater(screen, "SettingTop")
            soundGuard.restart()
        } else if ((soundStage === "shown" || soundStage === "back" || soundStage === "up") && player) {
            // on Sony's player screen: the page itself there, Now Playing in front (Sony stays under it)
            soundGuard.stop()
            standDown(true)
            soundStage = "ready"
            placeLater.restart()
            if (!nowShown) unprepLater.restart()
        } else if (soundStage === "prep" && screen === soundFrom) {
            // (still where it was)
        } else if (soundStage === "shown" || soundStage === "back" || soundStage === "up") {
            // Sony went elsewhere (its Library button on the effect, …): the page is not there
            soundStage = ""
            soundGuard.stop()
            standDown(false)
            placeLater.restart()
        } else if (soundStage === "ready" || soundStage === "prep") {
            // Sony left its player screen by itself (its Library button there): as Sony would, the
            // page goes too (back where it was: it stays)
            var back = screen === soundFrom
            if (!back) diag("sound settings: Sony went to " + screen + " (" + soundStage + ")")
            standDown(true)
            soundDone(screen)
            if (!back) closePanel()
        } else if (soundStage !== "") {
            diag("sound settings: Sony went to " + screen + " (" + soundStage + ")")
            if (swipeGrid && swipeGrid.y !== swipeGrid.baseY && soundStage === "drag") swipeGrid.y = swipeGrid.baseY
            standDown(true)
            soundDone(screen)
        }
    }
    // the page is the screen's again (in front where Sony is now, as it was)
    function soundDone(screen) {
        soundStage = ""
        wantSound = false
        wantSettings = false
        wantSony = false
        soundGuard.stop()
        unprepLater.stop()
        if (panel && isOpen) panel.enabled = true
        if (screen !== "") openedOn = screen
        if (closeWhenBack) {
            closeWhenBack = false
            if (fadeHeld) { fadeHeld = false; endFade() }    // (the fade done: Home now)
            else fadeToHome()                                 // (no-op while it fades)
        }
        placeLater.restart()
        if (nowShown) prepLater.restart()
    }

    // -- a swipe up on Home: Now Playing comes up in Sony's player screen's place
    Connections {
        target: home.sc
        ignoreUnknownSignals: true
        onStartedSwipe: home.homeSwipe(direction)
        onChangedSwipeDirection: home.homeSwipe(direction)
        onFinishedSwipeAction: {
            home.forgetNav()
            if (!completed && home.soundStage === "up") { home.soundStage = ""; home.standDown(false) }
            // r40: Sony's swipes end here, not in screenIDChanged / updateScreen: its buttons' catchers
            // are placed again once it has settled (the Options catcher was missing on the sound
            // settings page a swipe up from Sony's player landed on)
            if (completed) { home.readHome(); home.leaveIfAway(); placeLater.restart() }
        }
    }
    function homeSwipe(direction) {
        if (standing && picture) picture.scheduleUpdate()     // (the page as it is now, for the slide)
        if (soundStage === "up" && direction !== 2 && direction !== 0) { soundStage = ""; standDown(false); return }
        if (soundStage !== "" || direction !== 2 || isOpen || !netOwns) return
        readHome()
        if (screenNow !== "MusicPlayerTop" || !sc || !sc.lowerController) return
        var lower = String(sc.lowerController.screenID)
        if (!isPlayerScreen(lower)) return
        var key = net.src === "url" ? "dlna" : "music"
        if (!makePanel(key)) return
        soundKey = key
        soundFrom = "MusicPlayerTop"
        soundSeen = screenNow
        openedOn = "MusicPlayerTop"
        if (panel.showNowAtOnce) panel.showNowAtOnce()
        if (standIn(lower, false)) soundStage = "up"
    }

    property string soundNextOn: ""
    property string soundNextAction: ""
    // (after Sony's transition has settled: an action asked mid-transition may be dropped)
    function soundLater(on, action) { soundNextOn = on; soundNextAction = action; soundNext.restart() }
    Timer {
        id: soundNext
        interval: 150
        onTriggered: {
            if (!home.sc || String(home.sc.screenID) !== home.soundNextOn) return
            if (home.soundNextAction === "go") home.soundGo()
            else if (home.soundNextAction === "settings") home.settingsGo()
            else if (home.soundNextAction === "sony") home.sonyGo()     // r41
            else home.screenAction(home.soundNextAction)
        }
    }
    // Sony did not move as asked (nothing in its player, a dialog): where it stayed, as it would be
    Timer {
        id: soundGuard
        interval: 2500
        onTriggered: {
            var screen = home.sc ? String(home.sc.screenID) : ""
            home.diag("sound settings: Sony stayed on " + screen + " (" + home.soundStage + ")")
            home.soundSeen = screen
            // (r40: a fade to Home waiting for Sony: not longer)
            if (home.closeWhenBack && home.leaving) { home.closeWhenBack = false; home.fadeHeld = false; home.endFade() }
            var g = home.swipeGrid
            if (g && g.y !== g.baseY && home.soundStage === "effect") g.y = g.baseY   // (a drag left mid-way)
            if (home.isEffectScreen(screen) && home.standing) {
                home.soundStage = "shown"
            } else if (home.isPlayerScreen(screen)) {
                home.wantSettings = false
                home.standDown(true)
                home.soundStage = "ready"
                if (!home.nowShown) unprepLater.restart()
            } else {
                if (home.soundStage === "prep") home.prepGaveUp = true
                home.standDown(true)
                home.soundDone(screen)
            }
        }
    }
    function hideCatchers() {
        if (backCatcher) backCatcher.visible = false
        if (playerCatcher) playerCatcher.visible = false
        if (libraryCatcher) libraryCatcher.visible = false
        if (optionCatcher) optionCatcher.visible = false
        restoreSonyImages()
        playerImage = null
        optionImage = null
        backImage = null
        libraryImage = null
    }
    // Sony's screens settle after their transition: the go-to-player catcher is placed again then,
    // and now and then while it is shown (a screen may change its navigation bar by itself)
    // r41: "now and then" no longer walks Sony's item tree every 1.5 s (each walk held the GUI thread
    // 100-350 ms: touches waited, lists hitched): a tick checks what the last pass found
    // (checkPlacement); every 4th, about 6 s, is still a full pass, for what the check cannot see (its
    // walk now leaves out the grid screens beside the one on screen)
    Timer { id: placeLater; interval: 450; onTriggered: home.placePlayerCatcher() }
    Timer {
        id: placeCheck
        property int ticks: 0
        interval: 1500
        repeat: true
        running: home.takesPlayerButton
        onTriggered: home.checkPlacement(++ticks % 4 === 0)
    }
    // r41: the 1.5 s check without the walk: a full pass only when Sony's screen or the sound stage
    // changed since the last pass, the bar the last walk found went, moved or changed, Sony's waiting
    // player screen is drawn again, an image of Sony's under a catcher shows again, or the
    // go-to-player catcher is down though it has a place; otherwise only the old pass's cheap steps
    function checkPlacement(full) {
        if (full || placementStale()) { placePlayerCatcher(); return }
        if (isOpen) placePanel(lastNav)
        if (isEffectScreen(screenNow) || screenNow === "MusicPlayerTop") attachMiniBars()
    }
    function placementStale() {
        readHome()      // (against the screen the last pass placed for: other readers update screenNow too)
        if (screenNow !== placedScreen || soundStage !== placedStage || navChanged()) return true
        if (soundStage === "ready") { var c = currentCell(); if (c && c.visible) return true }
        if (!stillHidden(playerImage, playerCatcher) || !stillHidden(libraryImage, libraryCatcher)
                || !stillHidden(optionImage, optionCatcher) || !stillHidden(backImage, backCatcher)) return true
        if (!takesPlayerButton || soundMoving) return false     // (Sony's buttons meanwhile: hidden on purpose)
        if (!playerCatcher) return true
        if (playerCatcher.visible) return false
        if (onHome || isOpen) return true                       // (its slot there, image or not)
        var img = lastNav ? sonyNavImage(lastNav, "navi_player") : null   // (a few items: the bar's own)
        return !!(img && img.width > 0 && img.visible)
    }
    // Sony's image under a shown catcher still there and hidden
    function stillHidden(img, catcher) {
        return !img || !catcher || !catcher.visible || (!!img.parent && img.visible && img.opacity === 0)
    }

    // ---- Sony's dialogs (Options menu, …): they open over the page; meanwhile the catchers over
    // Sony's buttons stand aside, so Sony's Back closes the dialog
    property bool dialogUp: false
    readonly property var dm: dialogManagerOverride ? dialogManagerOverride : (typeof dialogManager !== "undefined" ? dialogManager : null)
    property var dialogManagerOverride: null   // tests
    Connections {
        target: home.dm
        ignoreUnknownSignals: true
        onDialogOpen: home.setDialogUp(true)
        onClosed: home.setDialogUp(false)
        onAccepted: home.setDialogUp(false)
        onRejected: home.setDialogUp(false)
        onDialogInitialize: home.setDialogUp(false)
    }
    // (r42: the power menu, PowerMenu.qml, is loaded by Sony's main window itself, for every screen)
    function setDialogUp(up) {
        forgetNav()
        dialogUp = up
        if (backCatcher) backCatcher.enabled = !up
        if (libraryCatcher) libraryCatcher.enabled = !up
        placePlayerCatcher()
        diag(up ? "dialog open" : "dialog closed")
    }

    // ---- r45 (owner: "If unsupported format supplied, show dialog mentioning that on Walkman
    // screen"): a song netplayd cannot play because of its format (a DLNA controller's Dolby Digital
    // Plus M4A, say) opens Sony's own message dialog over whatever screen shows, once for each such
    // song (netplayd's unplayableSeq). kMid0017 is Sony's OK dialog with the text it is given (Sony's
    // Settings opens it so for "all icons cannot be hidden"). What netplayd counted before this page
    // first read it, or before netplayd started again (its `run`), is not shown.
    property string unplayableRun: ""
    property int unplayableSeen: 0
    Connections {
        target: net
        onUnplayableSeqChanged: home.checkUnplayable()
        onRunChanged: home.checkUnplayable()
    }
    function unplayableText(what) {
        if (what === "DRM-protected") return Tn.t("This song can't be played: it is DRM-protected.")
        return what ? Tn.t("This song can't be played: %1 audio is not supported.", what)
                    : Tn.t("This song can't be played: its format is not supported.")
    }
    function checkUnplayable() {
        // (from the state itself: in the first property's change, Qt 5.3 has not yet worked out the
        // other's new value)
        var run = net.s.run || "", n = net.s.unplayableSeq || 0
        if (!run) return
        if (run !== unplayableRun) { unplayableRun = run; unplayableSeen = n; return }
        if (n <= unplayableSeen) { unplayableSeen = n; return }
        unplayableSeen = n
        if (!dm || typeof dm.open !== "function") return
        dm.open("kMid0017", "", unplayableText(net.s.unplayable || ""), 0)
        diag("unplayable dialog")
    }

    // ---- catchers over Sony's navigation buttons ------------------------------------------------
    property var backCatcher: null
    property var playerCatcher: null
    property var libraryCatcher: null
    property var optionCatcher: null
    // A touch area over one of Sony's navigation buttons, drawing Sony's own enabled image for it.
    Component {
        id: backCatcherComponent
        MouseArea {
            id: catcher
            property var owner: null
            property string normalImage: ""
            property string pressedImage: ""
            property string disabledImage: ""
            property bool active: true       // false: Sony's disabled image, taps caught and dropped
            property real imageX: -1   // where Sony draws its image, if found; else centred
            property real imageY: -1
            signal tappedButton()
            onClicked: if (active) tappedButton()
            Image {
                x: catcher.imageX >= 0 ? catcher.imageX : (catcher.width - width) / 2
                y: catcher.imageY > -1000 && catcher.imageX >= 0 ? catcher.imageY : (catcher.height - height) / 2
                source: !catcher.active && catcher.disabledImage !== "" ? catcher.disabledImage
                    : catcher.pressed ? catcher.pressedImage : catcher.normalImage
            }
        }
    }
    // Sony's image item for a navigation button (`part` of its source) on `nav`, if it has one.
    function sonyNavImage(nav, part) {
        return findChild(nav, function (c) { return c.source !== undefined && String(c.source).indexOf(part) >= 0 }, 0)
    }
    property var hiddenSonyImages: []
    function hideSonyImage(img) {
        if (!img || img.opacity === 0) return
        var h = hiddenSonyImages.slice(0)
        h.push({ item: img, opacity: img.opacity })
        hiddenSonyImages = h
        img.opacity = 0
    }
    function restoreSonyImages(only) {
        var keep = []
        for (var i = 0; i < hiddenSonyImages.length; i++) {
            var h = hiddenSonyImages[i]
            if (only && h.item !== only) { keep.push(h); continue }
            try { h.item.opacity = h.opacity } catch (e) { }
        }
        hiddenSonyImages = keep
    }
    // place `catcher` over `nav`'s button `part` (slot `slot` of 120 px when its image is not
    // found and `fallback` allows); the image item found, or null
    // r41: worked out first, then only what differs is set: a pass that changes nothing draws no frame
    // (the slot values set and then taken back cost one each pass)
    function placeCatcher(catcher, nav, part, slot, fallback, host) {
        var bottom = nav && nav.height > 0 ? nav.height : 72
        var w = 120, h = bottom, x = slot * 120, y = host.height - bottom, imageX = -1, imageY = -1
        var img = nav ? sonyNavImage(nav, part) : null
        var found = !!(img && img.width > 0 && img.visible)
        if (found) {
            var g = img.mapToItem(host, 0, 0)
            var n = nav.mapToItem(host, 0, 0)
            h = Math.max(nav.height, 1)
            y = n.y
            x = Math.max(0, Math.min(host.width - w, Math.round(g.x + img.width / 2 - w / 2)))
            imageX = Math.round(g.x - x)
            imageY = Math.round(g.y - y)
        }
        assign(catcher, "width", w)
        assign(catcher, "height", h)
        assign(catcher, "x", x)
        assign(catcher, "y", y)
        assign(catcher, "imageX", imageX)
        assign(catcher, "imageY", imageY)
        return found ? img : fallback ? null : undefined
    }
    function assign(item, name, value) { if (item[name] !== value) item[name] = value }

    // ---- go to the network player's Now Playing (Sony's go-to-player button) -------------------
    // r39: read when it matters, not bound: Sony's screenID does not tell a binding it changed (on the
    // player the page found itself "not on Home" on Home, as the screen was another while it loaded)
    property bool onHome: true
    property string screenNow: ""        // r39: Sony's screen, as last read (for the mini bar)
    function readHome() {
        var id = sc ? String(sc.screenID) : ""
        screenNow = id
        onHome = id === "MusicPlayerTop" || id === ""
        return onHome
    }
    // r41: the go-to-player button opens the owner's player, and on a player that is not the owner's
    // it is enabled: on Sony's player screen with the network player's turn (as on any screen of
    // Sony's: its Now Playing slides up), and on the network player's Now Playing with Sony's turn
    // (Sony's player screen: toSonyPlayer). On the owner's own player it is greyed: Sony's own on its
    // player screen (no catcher), the catcher's disabled image on Now Playing.
    readonly property bool takesPlayerButton: (netOwns || nowShown) && !dialogUp
    readonly property bool playerButtonActive: !(nowShown && netOwns)
    onPlayerButtonActiveChanged: if (playerCatcher && playerCatcher.visible) playerCatcher.active = playerButtonActive
    // the network player has the output (it plays, or played last and Sony's player has not since)
    // r41: whose turn it is follows netplayd's `owner` (NetState.owner: "sony" once Sony's player took
    // over, "net" once the network player started, pauses change neither), and with it the mini bar
    // over Sony's, the swipe up from Home, the go-to-player button and its slide-up: with "sony" all
    // are Sony's own. The guess before counted any track paused here (net.active), so with Sony's
    // player paused everything went back to YouTube. Sony's player playing now is Sony's turn even
    // before netplayd says so. Without the field (an older netplayd), the guess as before.
    readonly property bool netOwns: net.src !== "" && !sonyPlaying
        && (net.owner !== "" ? net.owner === "net" : lastSource === "net" || net.active)
    onTakesPlayerButtonChanged: placePlayerCatcher()
    // the network player's own Now Playing is in front (the page it would open, showing it)
    readonly property bool nowShown: isOpen && panel.showNow === true && panelKey === (net.src === "url" ? "dlna" : "music")
    onIsOpenChanged: placePlayerCatcher()
    property var playerImage: null
    function placePlayerCatcher() {
        beginNavPass()
        try { placeCatchers() } catch (e) { endNavPass(); throw e }   // (not `finally`: nothing on the player uses it yet)
        noteNav(lastNav)        // (the check compares with the bar as this pass left it, walked or not)
        endNavPass()
    }
    property string placedStage: ""      // (r41: the sound stage and Sony's screen the last pass placed for)
    property string placedScreen: ""
    function placeCatchers() {
        placedStage = soundStage
        readHome()
        placedScreen = screenNow
        // (after Sony's own layout of its screens: the page's size, and Sony's waiting player screen
        // hidden again, Sony shows it as it lays its screens out)
        if (isOpen) placePanel()
        if (soundStage === "ready") hideWaiting(true)
        if (isEffectScreen(screenNow) || screenNow === "MusicPlayerTop") attachMiniBars()
        if (soundMoving) {
            // Sony moving under the page: its buttons are Sony's meanwhile, but while Now Playing is
            // in front Back stays the page's
            var menu = soundStage === "prep" || soundStage === "unprep"
            if (!menu) { hideCatchers(); return }
            if (playerCatcher) playerCatcher.visible = false
            if (libraryCatcher) libraryCatcher.visible = false
            if (optionCatcher) optionCatcher.visible = false
            if (playerImage) restoreSonyImages(playerImage)
            if (optionImage) restoreSonyImages(optionImage)
            playerImage = null
            optionImage = null
            return
        }
        var host = pageHost()
        if (!playerCatcher) {
            playerCatcher = backCatcherComponent.createObject(host, { owner: home, objectName: "patchmanNetPlayerCatcher",
                normalImage: "qrc:/btn_audio_navi_player_normal.png", pressedImage: "qrc:/btn_audio_navi_player_pressed.png",
                disabledImage: "qrc:/btn_audio_navi_player_disable.png" })
            if (!playerCatcher) return
            playerCatcher.tappedButton.connect(function () { home.goToNowPlaying() })
        }
        if (playerCatcher.parent !== host) playerCatcher.parent = host
        playerCatcher.z = 1.5
        var placed = undefined
        if (takesPlayerButton) {
            // over the go-to-player image of the navigation bar on screen; on Home, Sony's slot
            // when its image is not found
            placed = placeCatcher(playerCatcher, currentNavigationBar(), "navi_player", 1, onHome || isOpen, host)
        }
        if (playerImage && playerImage !== placed) { restoreSonyImages(playerImage); playerImage = null }
        if (placed !== undefined) {
            if (placed) { hideSonyImage(placed); playerImage = placed }
            playerCatcher.active = playerButtonActive
            playerCatcher.visible = true
        } else {
            playerCatcher.visible = false
        }
        // r39: Library too (a page opened again is made visible after layout() placed things)
        placeLibraryCatcher()
        placeOptionCatcher()
        placeEffectBack(host)
    }
    // r39: on Sony's sound effect (the page faded out), Sony's Back fades the page in again and goes
    // back under it, as Sony's go-to-player button there does (the go-to-player catcher)
    property var backImage: null
    function placeEffectBack(host) {
        if (!backCatcher) return
        var img = soundStage === "shown" && !dialogUp && !isOpen
            ? placeCatcher(backCatcher, currentNavigationBar(), "navi_back", 0, false, host) : undefined
        if (backImage && backImage !== img) { restoreSonyImages(backImage); backImage = null }
        if (img) {
            if (backCatcher.parent !== host) backCatcher.parent = host
            backCatcher.z = 1.5
            hideSonyImage(img)
            backImage = img
            backCatcher.enabled = true
            backCatcher.visible = true
        } else if (!isOpen) {
            backCatcher.visible = false
        }
    }
    // r39: while the network player's Now Playing is in front, Sony's Options button opens its player
    // options (the digital level meter, Sony's sound settings), as on Sony's player screen
    // r45 (owner's request): on the card emulator's page, the page's options (NfcHomePage.showOptions)
    readonly property bool nfcShown: isOpen && panelKey === "nfc" && !!panel && typeof panel.showOptions === "function"
    onNfcShownChanged: placePlayerCatcher()
    function placeOptionCatcher() {
        var host = panel ? panel.parent : pageHost()
        if (!optionCatcher) {
            optionCatcher = backCatcherComponent.createObject(host, { owner: home, objectName: "patchmanNetOptionCatcher",
                normalImage: "qrc:/btn_navi_option_normal.png", pressedImage: "qrc:/btn_navi_option_pressed.png" })
            if (!optionCatcher) return
            optionCatcher.tappedButton.connect(function () { home.optionTapped() })
        }
        if (optionCatcher.parent !== host) optionCatcher.parent = host
        optionCatcher.z = 1.5
        // (r40: also on Sony's own player's sound settings, where Sony's menu had no Settings)
        var effect = (soundStage === "shown" || soundStage === "") && isEffectScreen(screenNow) && !isOpen
        var img = (nowShown || effect || nfcShown) && !dialogUp ? placeCatcher(optionCatcher, currentNavigationBar(), "navi_option", 3, true, host) : undefined
        if (optionImage && optionImage !== img) { restoreSonyImages(optionImage); optionImage = null }
        if (img !== undefined) {
            if (img) { hideSonyImage(img); optionImage = img }
            optionCatcher.visible = true
        } else {
            optionCatcher.visible = false
        }
    }
    property var optionImage: null
    function optionTapped() {
        if (soundStage === "shown" || (soundStage === "" && isEffectScreen(screenNow) && !isOpen)) { openEffectOptions(); return }
        if (nfcShown) { panel.showOptions(); return }
        if (panel && panel.showPlayerOptions) panel.showPlayerOptions()
    }
    // r39: on Sony's sound effect (Sony's sound settings, the page's picture waiting above), Sony's
    // Options menu for it with Settings added: Sony's own rows (its navigation bar's model, the one
    // Sony's Options button opens) passed through as they are, and one of Patchman's after them;
    // a row of Sony's goes back to Sony as its navigation bar's option(listIndex)
    QtObject {
        id: effectMenu
        property var sony: null
        property int sonyCount: 0
        property var extra: []
        function count() { return sonyCount + extra.length }
        function level(i) { return i < sonyCount ? sony.level(i) : 1 }
        function listData(i) { return i < sonyCount ? sony.listData(i) : extra[i - sonyCount].label }
        function listIndex(i) { return i < sonyCount ? sony.listIndex(i) : 200 + i - sonyCount }
        function parentIndex(i) { return i < sonyCount ? sony.parentIndex(i) : -1 }
        function type(i) { return i < sonyCount ? sony.type(i) : 0 }
        function coverIcon(i) { return i < sonyCount ? sony.coverIcon(i) : extra[i - sonyCount].icon }
    }
    property bool effectMenuOpen: false
    property var effectNav: null
    function openEffectOptions() {
        if (!dm || typeof dm.open !== "function") return
        forgetNav()
        var nav = currentNavigationBar()
        var model = nav && nav.optionMenuModel ? nav.optionMenuModel : null
        var n = 0
        try { n = model && typeof model.count === "function" ? model.count() : 0 } catch (e) { n = 0 }
        effectMenu.sony = model
        effectMenu.sonyCount = n
        effectMenu.extra = [{ label: Tn.t("Settings"), icon: "qrc:/ic_option_settings.png", action: "settings" }]
        var shown = dm.open("kMid9211", "", "", effectMenu)
        if (!shown || shown === "NoneDialog") return
        effectNav = nav
        effectMenuOpen = true
        dm.selected.connect(effectSelected)
        dm.closed.connect(effectClosed)
        dm.accepted.connect(effectClosed)
        dm.rejected.connect(effectClosed)
    }
    function effectSelected(id) {
        var i = parseInt(id), nav = effectNav
        effectClosed()
        if (i >= 200) {
            var row = effectMenu.extra[i - 200]
            if (row && row.action === "settings") {
                if (soundStage === "") sonySettings()      // (Sony's own player's sound settings)
                else openSystemSettings()
            }
        } else if (nav && typeof nav.option === "function") {
            nav.option(i)
        }
    }
    function effectClosed() {
        if (!effectMenuOpen) return
        effectMenuOpen = false
        effectNav = null
        dm.selected.disconnect(effectSelected)
        dm.closed.disconnect(effectClosed)
        dm.accepted.disconnect(effectClosed)
        dm.rejected.disconnect(effectClosed)
    }
    // r40: Settings from the sound settings of Sony's own player (no page of the network player
    // involved): Sony's SettingTop straight from the effect, which Patchman adds to Sony's screen
    // table (ScreenSettings.json: the entry Sony's player screen has, on the eight "…FromPlayer"
    // effects), so Sony's Back from its settings comes back to the effect. Where the table has no
    // such entry Sony stays: then by way of its player screen (Sony's slide down, SettingTop there).
    property bool sonySettingsWanted: false
    property string sonySettingsFrom: ""
    function sonySettings() {
        readHome()
        sonySettingsFrom = screenNow
        screenAction("SettingTop")
        if (isEffectScreen(screenNow)) sonySettingsDirect.restart()
        diag("settings from Sony's " + screenNow)
    }
    Timer {
        id: sonySettingsDirect
        interval: 700
        onTriggered: {
            home.readHome()
            if (home.screenNow !== home.sonySettingsFrom || !home.isEffectScreen(home.screenNow)) return
            home.diag("settings: Sony stayed on " + home.screenNow + ", by way of its player screen")
            home.sonySettingsWanted = true
            sonySettingsGuard.restart()
            if (!home.screenAction("SwipeDown")) { home.sonySettingsWanted = false; sonySettingsGuard.stop() }
        }
    }
    function sonySettingsStep(screen) {
        if (!isPlayerScreen(screen)) return
        sonySettingsWanted = false
        sonySettingsGuard.stop()
        soundLater(screen, "SettingTop")                  // (once Sony's slide has settled)
    }
    Timer { id: sonySettingsGuard; interval: 2500; onTriggered: home.sonySettingsWanted = false }
    property string diagLib: ""
    // r41: with the page not open (Library: Home's tiles or one of Sony's lists, and any other screen
    // of Sony's the button is caught on), Now Playing slides up alone over Sony's screen, with the
    // page's own slide (its Behavior: 240 ms OutCubic, as when it opens inside the page); the page's
    // parts come under it once it is up, so Back still slides it down onto the page and Back again
    // closes the page to the screen it was opened on. Before, the page came in from the right
    // (r16's slide) with Now Playing already up: a page just made places Now Playing at once (it slides
    // only once it has its size), and a page made before was often still showing it. On Sony's sound
    // effect it stays Sony's slide down: Now Playing is above the effect in Sony's grid, and Sony goes
    // back to its player screen under it.
    function goToNowPlaying() {
        if (soundStage === "shown") { soundBack(); return }   // on Sony's sound effect: back from it
        if (nowShown && !netOwns) { toSonyPlayer(); return }   // r41: Sony's turn: Sony's player
        var key = net.src === "url" ? "dlna" : "music"
        if (isOpen && panelKey === key) { if (panel.showNow !== undefined) panel.showNow = true }
        else nowFromSony(key)
        diag("go to now playing " + key)
    }
    function nowFromSony(key) {
        stopFade()                              // (a page fading away to Home goes at once first)
        if (!makePanel(key)) return
        if (typeof panel.nowBelow === "function") panel.nowBelow()   // (before the page shows)
        openPanel(key, true)                    // (quiet: not the page's entrance)
        if (typeof panel.nowUp === "function") panel.nowUp()
        else if (panel.showNow !== undefined) panel.showNow = true
    }
    // r41: the go-to-player button on the network player's Now Playing while it is Sony's turn: Sony's
    // player screen, with the transition Sony gives its go-to-player button (its NowPlaying action from
    // its screens: ScreenSettings.json's default effect, "fade", in one window: TransitFaderAnimation's
    // faderScreenAnim, Sony's own component driven as FrameWork drives it). Now Playing is the screen
    // leaving: the whole page fades out (nothing of the page under Now Playing shows, it does not slide
    // down) over Sony's player screen, held at 0 and then shown whole. Sony waits on its player screen
    // under Now Playing (soundPrep, "ready"); not there yet, it is sent first. It stays there: the
    // hand-off ends without its slide back.
    property bool wantSony: false
    property string faderUrl: "qrc:/framework/TransitFaderAnimation.qml"   // (tests: a stand-in)
    property var fader: null             // Sony's TransitFaderAnimation (false: not loadable)
    function sonyFader() {
        if (fader !== null) return fader || null
        var c = Qt.createComponent(faderUrl)
        fader = c.status === Component.Ready ? c.createObject(home) : null
        if (!fader) { diag("Sony's transition unavailable: " + c.errorString()); fader = false; return null }   // (r45: each page open asks: not an error line)
        fader.effect = "fade"
        fader.isSameWindow = true
        fader.runningChanged.connect(function () { if (!home.fader.running) home.faderEnded() })
        return fader
    }
    function toSonyPlayer() {
        if (soundStage === "") { prepGaveUp = false; soundPrep() }
        if (soundStage === "ready") sonyGo()
        else if (soundStage === "prep") wantSony = true
    }
    function sonyGo() {
        wantSony = false
        readHome()
        if (soundStage !== "ready" || !panel || !isPlayerScreen(screenNow)) return
        if (move === "open") stopMove()      // r45: still coming in: whole at once (before Sony's turn)
        var cell = currentCell(), f = sonyFader()
        soundStage = "sony"                  // (Sony's player screen drawn again: hideWaiting)
        panel.enabled = false
        hideCatchers()                       // (Sony's buttons for its player screen)
        diag("to Sony's player from Now Playing")
        if (!f || !cell) { sonyThere(); return }
        f.beforeScreen = panel
        f.afterScreen = cell
        f.start()
        if (!f.running) sonyThere()
    }
    // r45: Sony's component moving the page in or out (pageIn, fadeToHome): "open", "close" or ""
    property string move: ""
    // as FrameWork when Sony's transition ends: both whole again; the page in front if it came, gone
    // (before it is whole again) if it went
    function faderEnded() {
        var m = move
        move = ""
        if (m === "close" && panel) panel.visible = false
        sonyThere()
        if (m === "open") {
            curtain.visible = false
            curtain.parent = home
        } else if (m === "close") {
            homeLater.restart()             // (black for a while, as Sony putting Home up: r39)
        }
    }
    // r45: a move cut short (Library or Back as the page comes in, Sony leaving Home): at once where
    // it was going. Sony's component has no stop of its own: its running animation is completed.
    function stopMove() {
        if (move === "" || !fader) return
        var r = fader.resources
        for (var i = 0; i < r.length; i++)
            if (r[i].running === true && typeof r[i].complete === "function") r[i].complete()
        if (move !== "") faderEnded()
    }
    // as FrameWork when Sony's transition ends: both whole again; the page goes, Sony stays
    function sonyThere() {
        if (fader) {
            if (fader.beforeScreen) fader.beforeScreen.opacity = 1
            if (fader.afterScreen) fader.afterScreen.opacity = 1
            fader.beforeScreen = null
            fader.afterScreen = null
        }
        if (soundStage !== "sony") return
        if (panel) { panel.visible = false; panel.enabled = true }
        closePanel()
        readHome()
        soundDone(screenNow)
    }

    // ---- r39: Sony's mini player, the network player's ------------------------------------------
    // Sony's music window shows a bar under its sound effect screens (basicPlayerControls: the
    // playing song's title, shuffle, previous, play/pause, next, repeat), fed by Sony's player: with
    // the network player playing, it showed Sony's song, and its play button started Sony's player.
    // NetMiniBar.qml goes into each such bar (a child filling it, above Sony's own parts, so it moves,
    // changes height and fades with it, under Sony's dialogs) and shows the network player's song
    // and buttons there while the network player has the output.
    property var miniBars: []
    property string miniLookedOn: ""     // (not found there: not looked for again on that screen)
    function isSonyBar(c) {
        return c && c.shuffleButtonClicked !== undefined && c.repeatButtonClicked !== undefined
            && c.prevButtonClicked !== undefined && c.properties !== undefined
    }
    function findAll(item, test, depth, out) {
        if (!item || depth > 14) return out
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (test(c)) out.push(c)
            else findAll(c, test, depth + 1, out)
        }
        return out
    }
    function attachMiniBars() {
        var kept = []
        for (var i = 0; i < miniBars.length; i++) if (miniBars[i] && miniBars[i].parent) kept.push(miniBars[i])
        if (kept.length && kept.length === miniBars.length) return
        if (!kept.length && miniLookedOn === screenNow) return
        miniBars = kept
        var bars = findAll(sonyMain() || windowRoot(), isSonyBar, 0, [])
        var made = []
        for (var j = 0; j < bars.length; j++) {
            var have = false
            for (var k = 0; k < kept.length; k++) if (kept[k].parent === bars[j]) have = true
            if (have) continue
            var comp = Qt.createComponent(uiDir + "NetMiniBar.qml")
            if (comp.status !== Component.Ready) { diag("cannot make the mini bar: " + comp.errorString(), true); return }
            var b = comp.createObject(bars[j], { net: net })
            if (!b) continue
            b.z = 100
            b.visible = Qt.binding(function () { return home.netOwns && (home.isEffectScreen(home.screenNow) || home.screenNow === "MusicPlayerTop") })
            // on Home, as Sony's: a swipe up on it (or a tap on its title) goes to the player
            // screen, which brings Now Playing up in its place
            b.openPlayer.connect(function () { if (home.screenNow === "MusicPlayerTop" && home.soundStage === "" && !home.isOpen) home.screenAction("SwipeUp") })
            made.push(b)
            var g = bars[j].mapToItem(null, 0, 0)
            diag("mini bar over Sony's at " + Math.round(g.x) + "," + Math.round(g.y) + " " + Math.round(bars[j].width) + "x" + Math.round(bars[j].height)
                 + (bars[j].visible ? "" : " (hidden)"))
        }
        miniBars = kept.concat(made)
        miniLookedOn = miniBars.length ? "" : screenNow
        if (!bars.length) diag("mini bar: Sony's not found on " + screenNow)
    }

    // ---- the pages ---------------------------------------------------------------------------
    // r42: the YouTube Music page is compiled in the background a few seconds after start-up (Home,
    // and this file, are made with Sony's app) and kept, so its first open only makes it: before,
    // the tap compiled it, MusicPanel.qml with all its parts (Now Playing, Up next, Favorites, the
    // meters), holding the GUI thread meanwhile (Qt compiles on its loader thread; an asynchronous
    // compile does not hold the GUI thread). A page tapped while it compiles opens once it is ready
    // (openWhenReady); one tapped before is compiled on the tap, as before (on the host 22 ms where an
    // asynchronous compile took 42: the loader thread hands it back later).
    property int warmDelay: 4000          // (tests: 0, none)
    property var compiled: ({})           // file -> its Component, kept
    property real warmStart: 0
    property int warmMs: -1               // (diag: the background compile's time)
    Timer { id: warmUp; interval: Math.max(1, home.warmDelay); running: home.warmDelay > 0; onTriggered: home.warm("MusicPanel.qml") }
    function warm(file) {
        if (compiled[file]) return
        warmStart = Date.now()
        var c = Qt.createComponent(uiDir + file, Component.Asynchronous)
        if (!c) return
        keepComponent(file, c)
        if (c.status === Component.Loading) c.statusChanged.connect(function () { if (c.status !== Component.Loading) home.warmMs = Date.now() - home.warmStart })
        else warmMs = Date.now() - warmStart
    }
    function keepComponent(file, c) { var m = compiled; m[file] = c; compiled = m }
    // the page's component: the one compiled before, or (`wait`) the one still being compiled in the
    // background (Loading), or compiled now
    function pageComponent(file, wait) {
        var c = compiled[file]
        if (c && (c.status === Component.Ready || (c.status === Component.Loading && wait))) return c
        c = Qt.createComponent(uiDir + file)
        if (c && (c.status === Component.Ready || c.status === Component.Loading)) keepComponent(file, c)
        return c
    }
    property var compiling: null          // (makePanel: the page's component, still being compiled)
    property string madeNote: ""          // (diag: how the page was made)
    // the page `key` made (not shown), or the one there is; false if it cannot be made, or (`wait`:
    // r42) is still being compiled (`compiling`)
    function makePanel(key, wait) {
        var host = pageHost()
        compiling = null
        if (!panel || panelKey !== key) {
            var file = key === "dlna" ? "ReceiverPanel.qml" : key === "nfc" ? "NfcHomePage.qml" : "MusicPanel.qml"   // (r43: the card emulator)
            var t0 = Date.now()
            var comp = pageComponent(file, !!wait)
            if (comp && comp.status === Component.Loading) { compiling = comp; return false }
            var compileMs = Date.now() - t0
            if (panel) { panel.destroy(); panel = null }
            if (!comp || comp.status !== Component.Ready) {
                // r39: in the diagnostics too (Sony's app shows no console)
                console.log("[PatchmanNet] " + file + ": " + (comp ? comp.errorString() : "no component"))
                diag("cannot open " + file + ": " + (comp ? comp.errorString() : "no component"), true)
                return false
            }
            t0 = Date.now()
            panel = comp.createObject(host, { net: net, visible: false, dialogs: dm })
            if (!panel) return false
            madeNote = "made in " + (Date.now() - t0) + " ms" + (compileMs > 1 ? ", compiled on the tap in " + compileMs + " ms"
                       : warmMs >= 0 && file === "MusicPanel.qml" ? ", compiled " + warmMs + " ms in the background" : "")
            panelKey = key
            panel.closed.connect(function () { home.libraryTapped() })   // (the DLNA page's Library icon)
            // r42: the page's own timings (Home from netplayd's cache, fresh, with all its artwork)
            if (panel.note) panel.note.connect(function (text) { home.diagLine(text) })
            if (panel.soundSettings) panel.soundSettings.connect(function () { home.openSoundSettings() })
            if (panel.soundDrag) panel.soundDrag.connect(function (lift) { home.soundDrag(lift) })
            if (panel.systemSettings) panel.systemSettings.connect(function () { home.openSystemSettings() })
            if (panel.openWifi) panel.openWifi.connect(function () { home.openWifi() })
            if (panel.soundDragEnd) panel.soundDragEnd.connect(function (lift, speed) { home.soundDragEnd(lift, speed) })
            placePanel()
        }
        if (panel.parent !== host) panel.parent = host
        return true
    }
    function openPanel(key, quiet) {
        var back = leaving                  // (opened again as it goes: whole at once)
        stopFade()
        playerWindow = liveWindow || findWindow()
        openedOn = sc ? String(sc.screenID) : ""
        var tapped = Date.now()
        madeNote = ""
        if (!makePanel(key, true)) { if (compiling) openWhenReady(key, quiet, compiling); return }
        var host = pageHost()
        layout()
        var wasOpen = panel.visible || back
        panel.visible = true
        panel.shown()
        diag("open " + key + (madeNote !== "" ? " (" + madeNote + "; shown " + (Date.now() - tapped) + " ms after the tap)" : ""))
        if (!wasOpen && !quiet) pageIn()
        diagLater.restart()
    }
    // r42: the page tapped while it was being compiled: opened once it is ready, if Sony is still on
    // the screen it was tapped on (the last tap's page)
    property string pendingKey: ""
    property bool pendingQuiet: false
    property string pendingOn: ""
    property var pendingComp: null
    property real pendingSince: 0
    function openWhenReady(key, quiet, comp) {
        pendingKey = key
        pendingQuiet = !!quiet
        pendingOn = openedOn
        pendingSince = Date.now()
        if (pendingComp === comp) return
        if (pendingComp) pendingComp.statusChanged.disconnect(compileDone)
        pendingComp = comp
        comp.statusChanged.connect(compileDone)
    }
    function compileDone() {
        var c = pendingComp
        if (!c || c.status === Component.Loading) return
        c.statusChanged.disconnect(compileDone)
        pendingComp = null
        var key = pendingKey
        pendingKey = ""
        if (key === "" || (sc && String(sc.screenID) !== pendingOn)) return
        var waited = Date.now() - pendingSince
        openPanel(key, pendingQuiet)
        diagLine("open " + key + ": waited " + waited + " ms for its compile")
    }
    // r45 (owner's request): the page comes in as Sony's screens come in from Home (its library lists:
    // ScreenSettings.json gives them Sony's default effect, "fade", in one window), with Sony's own
    // component (TransitFaderAnimation's faderScreenAnim, driven as FrameWork drives it, as Settings'
    // pages and the go-to-player hand-off do): the screen leaving fades out over 100 ms (OutCirc), the
    // one arriving is held at 0 and shown whole at the end. Here Home is the screen leaving: Sony's
    // screens are not touched; a black curtain over Home, under the page, follows `homeHeld` (1 −
    // its opacity), which Sony's component fades out in Home's place. Before (r16) the page came in
    // from the right (x 64 to 0 and a fade in, 200 ms). Without Sony's component: whole at once.
    Item { id: homeHeld; objectName: "patchmanNetHomeHeld" }
    function pageIn() {
        var f = sonyFader()
        if (!f || f.running || !panel) return
        placeCurtain()
        move = "open"
        curtain.visible = true
        f.beforeScreen = homeHeld
        f.afterScreen = panel
        f.start()
        if (!f.running && move === "open") faderEnded()
        diag("page in: Sony's fade")
    }
    // What opened, where, and whether everything above it is visible: written to the runtime
    // folder (exported as sony_net-diag.txt), because the player's console output is not kept.
    property string diagUrl: "file:///data/sony-peq/runtime/net-diag.txt"
    property string diagText: ""
    // r41: only the errors (`error`: a page or part that cannot be made) unless
    // /data/sony-peq/runtime/net-debug exists (readable by the player: mode 644); each entry walks
    // Sony's item tree
    property bool diagOn: false
    property string diagFlagUrl: "file:///data/sony-peq/runtime/net-debug"
    function readDiagFlag() {
        var x = new XMLHttpRequest(), opened = false
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.HEADERS_RECEIVED) opened = true   // (a missing file skips it)
            if (x.readyState === XMLHttpRequest.DONE && (opened || x.responseText.length > 0)) home.diagOn = true
        }
        x.open("GET", diagFlagUrl)
        x.send()
    }
    Component.onCompleted: readDiagFlag()
    // r42: one line (the page's timings), without the state lines (they walk Sony's item tree, 100 to
    // 350 ms on the GUI thread: more than what they would time)
    function diagLine(text) {
        if (!diagOn) return
        diagText = diagText.split("\n").slice(-30).join("\n") + text + " @" + Date.now() + "\n"
        var x = new XMLHttpRequest()
        x.open("PUT", diagUrl)
        x.send(diagText)
    }
    function diag(tag, error) {
        if (!diagOn && !error) return
        forgetNav()
        var lines = [tag + " @" + Date.now()]
        var w = playerWindow
        lines.push("playerWindow " + (w ? String(w).substring(0, 48) + " " + w.width + "x" + w.height + " visible " + w.visible : "none"))
        var nav = currentNavigationBar()
        lines.push("navigationBar " + (nav ? nav.height + " visible " + nav.visible : "none")
                   + " (walk " + navWalks + ": " + navWalkItems + " items, " + navWalkMs + " ms); " + diagNav
                   + "; player catcher " + (playerCatcher && playerCatcher.visible ? "at " + playerCatcher.x + (playerImage ? " over Sony's image" : " (slot)") : "hidden")
                   + "; dialogManager " + (dm ? "found" : "none") + "; host " + (sonyMain() ? "Sony's main window" : "window root")
                   + "; last " + playedLast)
        // r39: the screen and the Library and Options catchers
        lines.push("screen " + (sc ? String(sc.screenID) : "none") + " onHome " + onHome + " open " + isOpen + " nowShown " + nowShown
                   + " sound " + (soundStage || "-") + (standing ? " standing" : "")
                   + "; library " + diagLib
                   + "; options " + (optionCatcher && optionCatcher.visible ? "at " + optionCatcher.x : "hidden"))
        if (panel) {
            var chain = [], p = panel
            while (p) {
                chain.push(String(p).substring(0, 40) + " " + Math.round(p.x) + "," + Math.round(p.y) + " " + Math.round(p.width) + "x" + Math.round(p.height)
                           + " v" + (p.visible ? 1 : 0) + " o" + p.opacity + " z" + p.z)
                p = p.parent
            }
            lines.push("chain " + chain.join(" | "))
        }
        diagText = diagText.split("\n").slice(-30).join("\n") + lines.join("\n") + "\n"
        var x = new XMLHttpRequest()
        x.open("PUT", diagUrl)
        x.send(diagText)
    }
    Timer { id: diagLater; interval: 1000; onTriggered: home.diag("open+1s") }
    // Sony's status bar stays visible (as the list search keyboard leaves it), and so does
    // Sony's navigation bar at the bottom (its Back, Now Playing and Library buttons).
    // (r39: the bar's height even while Sony has it hidden, in a transition: coming back from Sony's
    // settings the page took 72 px for it, not 40, and Sony's player screen showed under it)
    property real navHeight: 0
    // (r41: `given`, the 1.5 s check's bar, instead of a walk; only what differs is set)
    function placePanel(given) {
        if (!panel) return null
        var host = panel.parent
        var top = 54
        var nav = given !== undefined ? given : currentNavigationBar()
        if (nav && nav.height > 0) navHeight = nav.height
        var bottom = navHeight > 0 ? navHeight : 72
        assign(panel, "z", 1)
        assign(panel, "x", 0)
        assign(panel, "y", top)
        assign(panel, "width", host.width)
        assign(panel, "height", host.height - top - bottom)
        return nav
    }
    function layout() {
        beginNavPass()
        try { layoutPage() } catch (e) { endNavPass(); throw e }
        endNavPass()
    }
    function layoutPage() {
        if (!panel) return
        var host = panel.parent
        var nav = placePanel()
        if (!backCatcher) {
            backCatcher = backCatcherComponent.createObject(host, { owner: home, objectName: "patchmanNetBackCatcher",
                normalImage: "qrc:/btn_navi_back_normal.png", pressedImage: "qrc:/btn_navi_back_pressed.png" })
            if (backCatcher) backCatcher.tappedButton.connect(function () { home.back() })
        }
        if (backCatcher) {
            if (backCatcher.parent !== host) backCatcher.parent = host
            backCatcher.z = 1.5
            // over Sony's Back button, with Sony's enabled image for it (Sony greys it on Home)
            var img = placeCatcher(backCatcher, nav, "navi_back", 0, true, host)
            hideSonyImage(img)
            backCatcher.enabled = !dialogUp
            backCatcher.visible = true
            diagNav = "nav back image " + (img ? "found at " + backCatcher.x + "," + backCatcher.imageX + "/" + backCatcher.imageY : "not found (slot 0)")
        }
        placeLibraryCatcher()
    }
    // r39: Sony greys its Library button on Home; while a page is open over Home it is enabled (Sony's
    // own image) and closes the page. Elsewhere Sony's button works by itself (leaving the screen
    // closes the page).
    function placeLibraryCatcher() {
        readHome()
        var host = panel ? panel.parent : pageHost()
        if (!libraryCatcher) {
            libraryCatcher = backCatcherComponent.createObject(host, { owner: home, objectName: "patchmanNetLibraryCatcher",
                normalImage: "qrc:/btn_audio_navi_library_normal.png", pressedImage: "qrc:/btn_audio_navi_library_pressed.png" })
            if (!libraryCatcher) return
            libraryCatcher.tappedButton.connect(function () { home.libraryTapped() })
        }
        if (libraryCatcher.parent !== host) libraryCatcher.parent = host
        libraryCatcher.z = 1.5
        // (r39: also while Sony waits on its player screen under a page of Home's)
        var homes = onHome || (soundStage === "ready" && soundFrom === "MusicPlayerTop")
        var over = isOpen && homes
        var nav = over ? currentNavigationBar() : null     // (r41: looked for only when it is needed)
        var img = over ? placeCatcher(libraryCatcher, nav, "navi_library", 2, true, host) : undefined
        if (libraryImage && libraryImage !== img) { restoreSonyImages(libraryImage); libraryImage = null }
        if (img !== undefined) {
            if (img) { hideSonyImage(img); libraryImage = img }
            libraryCatcher.enabled = !dialogUp
            libraryCatcher.visible = true
        } else {
            libraryCatcher.visible = false
        }
        diagLib = (libraryCatcher.visible ? "at " + libraryCatcher.x + "," + libraryCatcher.y + " " + libraryCatcher.width + "x" + libraryCatcher.height
                   + (img ? " over Sony's image" : " (slot)") + " z" + libraryCatcher.z + " in " + String(libraryCatcher.parent).substring(0, 30)
                   : "hidden") + (nav || !over ? "" : " (no navigation bar)")
    }
    onOnHomeChanged: if (isOpen) placeLibraryCatcher()
    property var libraryImage: null
    // Library closes the page (Home's): while Sony waits on its player screen under it, once Sony is
    // back on Home under the page
    property bool closeWhenBack: false
    function libraryTapped() {
        // r39: Now Playing in front, Sony waiting on its player screen: Sony's own slide down to Home,
        // the page's picture in the player screen going down with it, as Library on Sony's player
        // screen does. (r40: only for Now Playing; the page's lists fade, pageToHome)
        if (soundStage === "ready" && nowShown) {
            readHome()
            if (standIn(screenNow, false)) {
                soundStage = "library"
                soundGuard.restart()
                if (!screenAction("SwipeDown")) { soundGuard.stop(); standDown(true); soundStage = "ready" }
                return
            }
        }
        pageToHome()
    }
    // r40: Home's page away to Home, by Library or Back, always Sony's fade (fadeToHome). While Sony
    // is on its player screen under the page (back from Sony's settings or a sound effect, or Now
    // Playing just gone), Sony goes back to Home under it meanwhile (its slide down, unseen behind
    // the page and then the black); the black stays until Sony is there (soundDone). (Before, Back
    // then showed Sony's player screen, and Library slid the page down.)
    readonly property bool sonyUnderPage: soundFrom === "MusicPlayerTop"
                                          && (soundStage === "ready" || soundStage === "prep" || soundStage === "unprep")
    function pageToHome() {
        if (soundStage === "ready" || soundStage === "prep" || soundStage === "unprep") {
            closeWhenBack = true
            prepLater.stop()
            unprepLater.stop()
            if (soundStage !== "unprep") {
                var there = soundStage === "ready"
                soundStage = "unprep"
                soundGuard.restart()
                if (there) screenAction("SwipeDown")
            }
        }
        fadeToHome()
    }
    // r39: the page away to Home as Library goes back to Home from Sony's own lists (filmed on the
    // player, 2026-11-30, at 60 fps: the list is black two frames after the tap, the screen between
    // the status bar and the navigation bar stays black, and Home, its mini player too, is there at
    // once about 230 ms after the tap). That is Sony's fade within a window (TransitFaderAnimation,
    // 0x613474, faderScreenAnim: 100 ms, the screen leaving fading out with OutCirc, the next one
    // shown only at the end) plus Sony's own time to put Home up. Home is already under the page, so
    // a black curtain over it, under the page, stands for the black; the page fades out over it,
    // then both go at once.
    // r45: with Sony's component the page fades out by it (the page the screen leaving, Home the one
    // arriving: `homeHeld` held at 0, the curtain black meanwhile), then the same black for a while
    // (homeLater); without it, r39's own fade (toHome).
    property bool leaving: false
    Rectangle {
        id: curtain
        objectName: "patchmanNetCurtain"
        color: "#000000"
        visible: false
        opacity: home.move === "open" ? 1 - homeHeld.opacity : 1    // (r45: Home fading out, in pageIn)
    }
    function placeCurtain() {
        curtain.parent = panel.parent
        curtain.x = 0
        curtain.y = panel.y
        curtain.width = panel.width
        curtain.height = panel.height
        curtain.z = panel.z - 0.01
    }
    function fadeToHome() {
        if (leaving) return
        if (!panel || !panel.visible || standing) { closePanel(); return }
        if (move === "open") stopMove()     // (Library as it came in: whole, then out)
        leaving = true
        panel.enabled = false
        hideCatchers()
        placeCurtain()
        curtain.visible = true
        var f = sonyFader()
        if (f && !f.running) {
            move = "close"
            f.beforeScreen = panel
            f.afterScreen = homeHeld
            f.start()
            if (!f.running && move === "close") faderEnded()
            diag("library: Sony's fade to Home")
            return
        }
        fadePage.from = panel.opacity
        toHome.restart()
        diag("library: fade to Home")
    }
    Timer { id: homeLater; interval: 130; onTriggered: home.endFade() }
    function stopFade() {
        if (!leaving) return
        closeWhenBack = false
        fadeHeld = false
        stopMove()
        homeLater.stop()
        toHome.stop()
        endFade()
    }
    // (Sony still on its way back to Home under the page: the black held until it is there)
    property bool fadeHeld: false
    function endFade() {
        if (!leaving) return
        if (closeWhenBack) { fadeHeld = true; return }
        leaving = false
        curtain.visible = false
        curtain.parent = home
        if (panel) { panel.visible = false; panel.opacity = 1; panel.enabled = true }
        closePanel()
    }
    SequentialAnimation {
        id: toHome
        NumberAnimation { id: fadePage; target: home.panel; property: "opacity"; to: 0; duration: 100; easing.type: Easing.OutCirc }
        PauseAnimation { duration: 130 }          // (black, as Sony putting Home up)
        onRunningChanged: if (!running) home.endFade()
    }
    property string diagNav: ""
    // r40: Patchman's Wi-Fi page (ui/wifi/WifiPanel.qml, as Settings ▸ Wi-Fi has it) over the page,
    // from the page's "Wi-Fi settings" button (NetNoWifi.qml); Sony's Back closes it first
    property var wifiPage: null
    function openWifi() {
        if (wifiPage || !panel) return
        var c = Qt.createComponent(uiDir + "../wifi/WifiPanel.qml")
        if (c.status !== Component.Ready) { diag("cannot open the Wi-Fi page: " + c.errorString(), true); return }
        wifiPage = c.createObject(panel.parent, { x: 0, y: panel.y, width: panel.width, height: panel.height, z: 1.2 })
        if (!wifiPage) return
        wifiPage.closed.connect(closeWifi)
        diag("Wi-Fi page")
    }
    function closeWifi() {
        if (!wifiPage) return
        wifiPage.destroy()
        wifiPage = null
    }
    function closePanel() {
        if (move === "open") stopMove()     // (Sony left Home as the page came in)
        closeWifi()
        if (panel) panel.visible = false
        if (backCatcher) backCatcher.visible = false
        if (libraryCatcher) libraryCatcher.visible = false
        if (optionCatcher) optionCatcher.visible = false
        optionImage = null
        restoreSonyImages()
        playerImage = null
        placePlayerCatcher()
    }
    // Back: the panel's own layers first, then the panel. False when no panel is open.
    function back() {
        if (soundStage === "shown") { soundBack(); return true }   // Sony's Back on its sound effect
        if (!isOpen) return false
        if (wifiPage) { if (wifiPage.close()) closeWifi(); return true }
        if (panel.back()) {
            // r40: out of the page to Home as Library does it: Sony's fade (pageToHome), also while
            // Sony waits on its player screen under Home's page
            readHome()
            if (onHome || sonyUnderPage) pageToHome()
            else closePanel()
        }
        return true
    }
    Component.onDestruction: {
        if (pendingComp) pendingComp.statusChanged.disconnect(compileDone)
        restoreSonyImages()
        if (panel) panel.destroy()
        if (backCatcher) backCatcher.destroy()
        if (playerCatcher) playerCatcher.destroy()
        if (libraryCatcher) libraryCatcher.destroy()
        if (optionCatcher) optionCatcher.destroy()
        for (var i = 0; i < miniBars.length; i++) if (miniBars[i]) miniBars[i].destroy()
        if (picture) picture.destroy()
    }
}
