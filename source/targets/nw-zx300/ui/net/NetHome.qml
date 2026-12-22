import QtQuick 2.3
import "../wifi"
import "NetText.js" as Tn

// Network player host on Home
Item {
    id: home
    objectName: "patchmanNetHome"
    property var contents: null
    property var playerWindow: null
    property var panel: null
    property string panelKey: ""
    property string uiDir: "file:///system/vendor/sony-peq/ui/net/"
    // not while its picture is in Sony's grid or fading to Home
    readonly property bool isOpen: panel !== null && panel.visible && !standing && !leaving

    NetState { id: net }
    property alias netState: net

    ///////////////////////////////////////
    // Player Window and Sony's Controls //
    ///////////////////////////////////////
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
    // Sony's navigation bar on the player window (hand-off and tests)
    function navigationBar() {
        var w = liveWindow || findWindow()
        return findChild(w, isNavigationBar, 0)
    }
    // Find the lowest visible nav bar (walk takes 100-350 ms)
    property int navWalks: 0             // tests, diag
    property int navWalkItems: 0         // last walk's items and time (diag)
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
        // Skip popups' own bars (volume), popups are drawn over the catchers
        var root = sonyMain() || windowRoot(), p5 = popupLayer(root)
        var grid = findGrid(), cell = currentCell()
        if (cell && cell.children === undefined) cell = null            // not a screen, walk all of the grid
        var walk = function (item, depth) {
            if (!item || depth > 12 || !item.visible || item.opacity === 0) return
            items++
            if (item !== p0 && isNavigationBar(item)) {
                var g = item.mapToItem(null, 0, 0)
                if (item.height > 0 && g.y > bestY) { best = item; bestY = g.y }
                return
            }
            if (item === grid && cell) { walk(cell, depth + 2); return }     // gridArea > Loader > screen
            var k = item.children           // read once, each read makes a new list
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
    // last found bar and its place (for the 1.5 s checkPlacement)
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
    // last found bar gone, hidden, moved or resized
    function navChanged() {
        if (!lastNavFound) return false     // none found, the full pass looks again
        var n = lastNav
        if (!n || !n.parent) return true
        var g = n.mapToItem(null, 0, 0)
        return (n.visible && n.opacity !== 0) !== lastNavShown || g.x !== lastNavX || g.y !== lastNavY || n.height !== lastNavH
    }
    // Sony's current player window (looked up live)
    property var windowOverride: null   // tests
    readonly property var liveWindow: windowOverride ? windowOverride
        : pickWindow(typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassettePlayerWindow : null)
    // If the window has no player controls, then use Sony's "Player" window
    function pickWindow(w) {
        if (w && w.basicPlayerControls !== undefined) return w
        try { if (typeof windowArea !== "undefined" && windowArea.cache["Player"]) return windowArea.cache["Player"] } catch (e) { }
        return w
    }
    // While Bluetooth is the output, wifid moves to 5 GHz
    property string wifiCommandUrl: "file:///tmp/patchman-wifi/ui/cmd.9"
    readonly property bool bluetoothOut: !!liveWindow && !!liveWindow.headerArea && liveWindow.headerArea.outputType === "Bluetooth"
    onBluetoothOutChanged: tellWifi()
    function tellWifi() {
        var x = new XMLHttpRequest()
        x.open("PUT", wifiCommandUrl)
        x.send("bluetooth\n" + (bluetoothOut ? "1" : "0") + "\n")
    }
    Timer { interval: 30000; repeat: true; running: home.bluetoothOut; onTriggered: home.tellWifi() }
    // Network change watch (else netplayd and the page hang)
    property string wifiStateUrl: "file:///tmp/patchman-wifi/ui/wifi.json"   // tests
    property int wifiInterval: 3000       // tests: shorter
    WifiState { id: netWifi; active: home.panel !== null; stateUrl: home.wifiStateUrl; interval: home.wifiInterval }
    readonly property string wifiKey: !netWifi.installed ? ""
        : netWifi.connected ? "c|" + (netWifi.hex !== "" ? netWifi.hex : netWifi.ssid) + "|" + netWifi.ip : "d"
    property int netSettle: 4000          // tests: shorter
    // one reload per change (netEpoch follows within netQuiet)
    property int netQuiet: 10000
    property real netReadAt: 0
    property var netSeen: null            // {wifi, epoch, run} as last taken
    property int netChanges: 0            // tests, diag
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
        if (!was) return                  // first look, just take it
        // "" = no reading or no wifid, nothing to compare
        var wifiMoved = was.wifi !== "" && now.wifi !== "" && now.wifi !== was.wifi
        var netMoved = was.run !== "" && now.run === was.run && now.epoch !== was.epoch
        var restarted = was.run !== "" && now.run !== "" && now.run !== was.run
        if (!wifiMoved && !netMoved && !restarted) return
        netChanges++
        if (now.wifi === "d") return      // read again once connected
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

    // Last player ("sony" / "net"), go-to-player follows it
    property string lastSource: ""
    readonly property string playedLast: net.owner !== "" ? net.owner : lastSource
    // If Sony's player starts, then netplayd lets the output go
    onSonyPlayingChanged: {
        if (sonyPlaying) {
            lastSource = "sony"
            net.sonyTookOver()              // "yield" if it plays, else "sony"
        }
        placePlayerCatcher()
    }
    // If netplayd is about to open the output, then pause Sony's first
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

    ////////////////////
    // Page Placement //
    ////////////////////
    function windowRoot() {
        var root = home
        while (root.parent) root = root.parent
        return root
    }
    function isDialogLayer(c) {
        return c && c.source !== undefined && String(c.source).indexOf("framework/Dialog.qml") >= 0
    }
    // Sony's main window, found from Home upwards
    function sonyMain() {
        var p = home.parent
        while (p) {
            for (var i = 0; i < p.children.length; i++) if (isDialogLayer(p.children[i])) return p
            p = p.parent
        }
        return null
    }
    // Sony's popup layer (FrameWork's popupParent), null if none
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
    // Page and catchers at z 1, Sony's layers from popupParent at z 2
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

    //////////////////////
    // Leaving and Back //
    //////////////////////
    // Close the page when Sony leaves its screen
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
    ////////////////////////////////////
    // Sound Settings and Now Playing //
    ////////////////////////////////////
    // Sony moves screens by DoAction names, effects only via SwipeUp
    readonly property var playerScreens: ["MusicPlayer", "MusicPlayerSpectrum", "MusicPlayerLevelMeter",
                                          "MusicPlayerDigitalLevelMeter", "SensMePlayer"]
    function isPlayerScreen(id) { return playerScreens.indexOf(id) >= 0 }
    function isEffectScreen(id) { return /FromPlayer$/.test(id) }
    // soundStage: where the sound settings hand-off is
    property string soundStage: ""
    property string soundKey: ""        // page key (music, dlna)
    property string soundFrom: ""       // page's screen (where Sony goes back to)
    property string soundSeen: ""       // changes come twice (screenIDChanged, updateScreen), act once
    property bool wantSound: false      // Sound settings asked before Sony got to its player screen
    // While Sony is under it, the page stays up
    readonly property bool soundCovering: soundStage !== "" && soundStage !== "shown"
    // Sony moving under the page (buttons are Sony's meanwhile)
    readonly property bool soundMoving: soundCovering && soundStage !== "ready"
    property var screenActionOverride: null   // tests (QML objects can't have DoAction)
    function screenAction(name) {
        if (screenActionOverride) { screenActionOverride(name); return true }
        if (!sc || typeof sc.DoAction !== "function") return false
        sc.DoAction(name)
        return true
    }

    // Page picture in Sony's grid
    property bool standing: false
    property var picture: null
    property var swipeGrid: null
    Component {
        id: pictureComponent
        // Use on, not visible (else the page shows over Sony's settings)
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
        // in Sony's main window (with its dialog layers), not the player window
        var w = sonyMain() || windowRoot()
        swipeGrid = findChild(w, function (c) { return c.deployScreen !== undefined && c.cache !== undefined && c.baseY !== undefined }, 0)
        return swipeGrid
    }
    // Put the page's picture into Sony's screen and hide the page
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
        standing = true                 // isOpen false, Sony's screens are on screen
        panel.visible = true
        if (!keepTouch) panel.enabled = false
        picture.on = true
        picture.scheduleUpdate()
        hideCatchers()
        return true
    }
    // Take the picture out of Sony's grid (page back in front, or closed)
    function standDown(show) {
        if (picture) { picture.on = false; picture.page = null; picture.parent = home }
        if (!standing) return
        standing = false
        if (!panel) return
        if (show) {
            openPanel(soundKey, true)
            if (soundFrom !== "") openedOn = soundFrom   // page's screen, where Sony goes back to
            panel.enabled = true
        } else {
            panel.visible = false
            panel.enabled = true
            closePanel()
        }
    }

    // Sony's player screen under Now Playing, not drawn meanwhile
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
    property bool prepGaveUp: false     // Sony didn't go, not again until Now Playing returns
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
    function soundMenu(open) { }        // Now Playing moves Sony now, not the menu
    // Options > Sound settings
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
    // Sony under the page, put the picture there and do Sony's slide
    function soundGo() {
        wantSound = false
        readHome()
        if (!standIn(screenNow, false)) { soundDone(screenNow); return }
        soundStage = "effect"
        if (!screenAction("SwipeUp")) { standDown(true); soundStage = "ready"; return }
        diag("sound settings from " + soundFrom)
        soundGuard.restart()
    }

    // Now Playing dragged up (Sony's grid follows the finger)
    function soundDrag(lift) {
        if (soundStage === "") { soundPrep(); return }          // not there yet, on release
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
            screenAction("SwipeUp")                     // Sony's slide from where the grid is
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

    // Options > Settings via Sony's player screen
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
    // Back or go-to-player on the effect, Sony's slide down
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
            else if (wantSony) soundLater(screen, "sony")
            else if (!nowShown) unprepLater.restart()
        } else if (soundStage === "library" && !player && !effect) {
            // Library after Sony's slide down, the page goes
            soundGuard.stop()
            soundStage = ""
            standDown(false)
            openedOn = screen
            placeLater.restart()
        } else if (soundStage === "settings" && player) {
            // Back from Sony's settings, Now Playing again (or the page)
            soundGuard.stop()
            standDown(true)
            soundStage = "ready"
            placeLater.restart()
            if (!nowShown) unprepLater.restart()
        } else if (soundStage === "settings" && screen === "MusicPlayerTop") {
            soundGuard.stop()                           // Library from Sony's settings, the page goes
            soundStage = ""
            standDown(false)
            placeLater.restart()
        } else if (soundStage === "settings") {
            soundGuard.stop()                           // Sony's settings screens
        } else if (soundStage === "unprep" && player) {
            soundLater(screen, "SwipeDown")             // arrived on the way back
            soundGuard.restart()
        } else if (soundStage === "unprep" && !effect) {
            soundDone(screen)
        } else if ((soundStage === "effect" || soundStage === "shown") && effect) {
            soundStage = "shown"                        // the effect (or the next one swiped to)
            soundGuard.stop()
            readHome()
            attachMiniBars()
            placeLater.restart()
        } else if ((soundStage === "shown" || soundStage === "back" || soundStage === "up") && player && wantSettings) {
            // On the way to Sony's settings from an effect, picture stays
            soundStage = "settings"
            wantSettings = false
            soundLater(screen, "SettingTop")
            soundGuard.restart()
        } else if ((soundStage === "shown" || soundStage === "back" || soundStage === "up") && player) {
            // On Sony's player screen, the page in front (Sony stays under it)
            soundGuard.stop()
            standDown(true)
            soundStage = "ready"
            placeLater.restart()
            if (!nowShown) unprepLater.restart()
        } else if (soundStage === "prep" && screen === soundFrom) {
            // still where it was
        } else if (soundStage === "shown" || soundStage === "back" || soundStage === "up") {
            // If Sony went elsewhere, then the page is not there
            soundStage = ""
            soundGuard.stop()
            standDown(false)
            placeLater.restart()
        } else if (soundStage === "ready" || soundStage === "prep") {
            // If Sony left its player screen by itself, then the page goes too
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
    // Page belongs to the screen again (in front where Sony is now)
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
            if (fadeHeld) { fadeHeld = false; endFade() }    // fade done, Home now
            else fadeToHome()                                 // no-op while fading
        }
        placeLater.restart()
        if (nowShown) prepLater.restart()
    }

    // Swipe up on Home, Now Playing in place of Sony's player screen
    Connections {
        target: home.sc
        ignoreUnknownSignals: true
        onStartedSwipe: home.homeSwipe(direction)
        onChangedSwipeDirection: home.homeSwipe(direction)
        onFinishedSwipeAction: {
            home.forgetNav()
            if (!completed && home.soundStage === "up") { home.soundStage = ""; home.standDown(false) }
            // Sony's swipes end here, place the catchers again once settled
            if (completed) { home.readHome(); home.leaveIfAway(); placeLater.restart() }
        }
    }
    function homeSwipe(direction) {
        if (standing && picture) picture.scheduleUpdate()     // page as it is now, for the slide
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
    // after Sony's transition settles (mid-transition actions may be dropped)
    function soundLater(on, action) { soundNextOn = on; soundNextAction = action; soundNext.restart() }
    Timer {
        id: soundNext
        interval: 150
        onTriggered: {
            if (!home.sc || String(home.sc.screenID) !== home.soundNextOn) return
            if (home.soundNextAction === "go") home.soundGo()
            else if (home.soundNextAction === "settings") home.settingsGo()
            else if (home.soundNextAction === "sony") home.sonyGo()
            else home.screenAction(home.soundNextAction)
        }
    }
    // If Sony didn't move as asked, then settle where it stayed
    Timer {
        id: soundGuard
        interval: 2500
        onTriggered: {
            var screen = home.sc ? String(home.sc.screenID) : ""
            home.diag("sound settings: Sony stayed on " + screen + " (" + home.soundStage + ")")
            home.soundSeen = screen
            // stop waiting for a fade to Home
            if (home.closeWhenBack && home.leaving) { home.closeWhenBack = false; home.fadeHeld = false; home.endFade() }
            var g = home.swipeGrid
            if (g && g.y !== g.baseY && home.soundStage === "effect") g.y = g.baseY   // drag left mid-way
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
    // Place the catchers again after transitions and periodically
    Timer { id: placeLater; interval: 450; onTriggered: home.placePlayerCatcher() }
    Timer {
        id: placeCheck
        property int ticks: 0
        interval: 1500
        repeat: true
        running: home.takesPlayerButton && home.screenLit
        // Full pass once a minute (its walk stops everything for a moment)
        onTriggered: home.checkPlacement(++ticks % 40 === 0)
    }
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    // 1.5 s check without the walk, true if a full pass is needed
    function checkPlacement(full) {
        if (full || placementStale()) { placePlayerCatcher(); return }
        if (isOpen) placePanel(lastNav)
        if (isEffectScreen(screenNow) || screenNow === "MusicPlayerTop") attachMiniBars()
    }
    function placementStale() {
        readHome()      // against the screen the last pass placed for
        if (screenNow !== placedScreen || soundStage !== placedStage || navChanged()) return true
        if (soundStage === "ready") { var c = currentCell(); if (c && c.visible) return true }
        if (!stillHidden(playerImage, playerCatcher) || !stillHidden(libraryImage, libraryCatcher)
                || !stillHidden(optionImage, optionCatcher) || !stillHidden(backImage, backCatcher)) return true
        if (!takesPlayerButton || soundMoving) return false     // Sony's buttons meanwhile, hidden on purpose
        if (!playerCatcher) return true
        if (playerCatcher.visible) return false
        if (onHome || isOpen) return true                       // its slot there, image or not
        var img = lastNav ? sonyNavImage(lastNav, "navi_player") : null   // a few items, the bar's own
        return !!(img && img.width > 0 && img.visible)
    }
    // Sony's image under a shown catcher still hidden
    function stillHidden(img, catcher) {
        return !img || !catcher || !catcher.visible || (!!img.parent && img.visible && img.opacity === 0)
    }

    ////////////////////
    // Sony's Dialogs //
    ////////////////////
    // Catchers stand aside while a dialog is up, so Back closes the dialog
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
    // PowerMenu.qml is loaded by Sony's main window itself
    function setDialogUp(up) {
        forgetNav()
        dialogUp = up
        if (backCatcher) backCatcher.enabled = !up
        if (libraryCatcher) libraryCatcher.enabled = !up
        placePlayerCatcher()
        diag(up ? "dialog open" : "dialog closed")
    }

    ///////////////////////
    // Unplayable Format //
    ///////////////////////
    // Sony's OK dialog (kMid0017) once per song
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
        // read from the state itself (Qt 5.3 updates the other property later)
        var run = net.s.run || "", n = net.s.unplayableSeq || 0
        if (!run) return
        if (run !== unplayableRun) { unplayableRun = run; unplayableSeen = n; return }
        if (n <= unplayableSeen) { unplayableSeen = n; return }
        unplayableSeen = n
        if (!dm || typeof dm.open !== "function") return
        dm.open("kMid0017", "", unplayableText(net.s.unplayable || ""), 0)
        diag("unplayable dialog")
    }

    ////////////////////////////////
    // Navigation Button Catchers //
    ////////////////////////////////
    property var backCatcher: null
    property var playerCatcher: null
    property var libraryCatcher: null
    property var optionCatcher: null
    // Touch area over a Sony navigation button, with Sony's enabled image
    Component {
        id: backCatcherComponent
        MouseArea {
            id: catcher
            property var owner: null
            property string normalImage: ""
            property string pressedImage: ""
            property string disabledImage: ""
            property bool active: true       // false: disabled image, taps dropped
            property real imageX: -1   // Sony's image x if found, else centred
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
    // Sony's image item for a nav button (part of its source)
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
    // Place a catcher over a nav button, returns the image item or null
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

    //////////////////
    // Go-to-player //
    //////////////////
    // Read when needed (Sony's screenID doesn't notify bindings)
    property bool onHome: true
    property string screenNow: ""        // Sony's screen as last read (for the mini bar)
    function readHome() {
        var id = sc ? String(sc.screenID) : ""
        screenNow = id
        onHome = id === "MusicPlayerTop" || id === ""
        return onHome
    }
    // Go-to-player opens whoever's turn it is
    readonly property bool takesPlayerButton: (netOwns || nowShown) && !dialogUp
    readonly property bool playerButtonActive: !(nowShown && netOwns)
    onPlayerButtonActiveChanged: if (playerCatcher && playerCatcher.visible) playerCatcher.active = playerButtonActive
    // Network player has the output (not while Sony's is playing)
    readonly property bool netOwns: net.src !== "" && !sonyPlaying
        && (net.owner !== "" ? net.owner === "net" : lastSource === "net" || net.active)
    onTakesPlayerButtonChanged: placePlayerCatcher()
    // our Now Playing is in front
    readonly property bool nowShown: isOpen && !!panel && panel.showNow === true && panelKey === (net.src === "url" ? "dlna" : "music")
    onIsOpenChanged: placePlayerCatcher()
    property var playerImage: null
    function placePlayerCatcher() {
        beginNavPass()
        try { placeCatchers() } catch (e) { endNavPass(); throw e }   // not finally (nothing on the player uses it yet)
        noteNav(lastNav)        // the check compares with this pass's bar
        endNavPass()
    }
    property string placedStage: ""      // sound stage and screen of the last pass
    property string placedScreen: ""
    function placeCatchers() {
        placedStage = soundStage
        readHome()
        placedScreen = screenNow
        // After Sony's layout, size the page and hide the waiting screen
        if (isOpen) placePanel()
        if (soundStage === "ready") hideWaiting(true)
        if (isEffectScreen(screenNow) || screenNow === "MusicPlayerTop") attachMiniBars()
        if (soundMoving) {
            // Sony moving under the page, buttons are Sony's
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
            // Over the go-to-player image (on Home, Sony's slot if no image)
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
        // Library too (a reopened page shows after layout())
        placeLibraryCatcher()
        placeOptionCatcher()
        placeEffectBack(host)
    }
    // On Sony's sound effect, Back brings the page back (like go-to-player)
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
    // Options: our Now Playing's, or the card emulator's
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
        // also on Sony's player's sound settings (Sony's menu lacks Settings)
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
    // On Sony's sound effect, Sony's Options rows plus Settings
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
                if (soundStage === "") sonySettings()      // Sony's player's sound settings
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
    // Settings from Sony's sound settings (SettingTop, else player screen)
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
        soundLater(screen, "SettingTop")                  // once Sony's slide has settled
    }
    Timer { id: sonySettingsGuard; interval: 2500; onTriggered: home.sonySettingsWanted = false }
    property string diagLib: ""
    // If the page is not open, then Now Playing slides up alone
    function goToNowPlaying() {
        if (soundStage === "shown") { soundBack(); return }   // on Sony's sound effect, back from it
        if (nowShown && !netOwns) { toSonyPlayer(); return }   // Sony's turn, Sony's player
        var key = net.src === "url" ? "dlna" : "music"
        if (isOpen && panelKey === key) { if (panel.showNow !== undefined) panel.showNow = true }
        else nowFromSony(key)
        diag("go to now playing " + key)
    }
    function nowFromSony(key) {
        stopFade()                              // a page fading to Home goes at once
        if (!makePanel(key)) return
        if (typeof panel.nowBelow === "function") panel.nowBelow()   // before the page shows
        openPanel(key, true)                    // quiet, no entrance
        if (typeof panel.nowUp === "function") panel.nowUp()
        else if (panel.showNow !== undefined) panel.showNow = true
    }
    // Go-to-player on Sony's turn, fade the page out
    property bool wantSony: false
    property string faderUrl: "qrc:/framework/TransitFaderAnimation.qml"   // tests use a stand-in
    property var fader: null             // Sony's TransitFaderAnimation (false = not loadable)
    function sonyFader() {
        if (fader !== null) return fader || null
        var c = Qt.createComponent(faderUrl)
        fader = c.status === Component.Ready ? c.createObject(home) : null
        if (!fader) { diag("Sony's transition unavailable: " + c.errorString()); fader = false; return null }   // each page open asks, not an error line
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
        if (move === "open") stopMove()      // still coming in, whole at once
        var cell = currentCell(), f = sonyFader()
        soundStage = "sony"                  // Sony's player screen drawn again (hideWaiting)
        panel.enabled = false
        hideCatchers()                       // Sony's buttons for its player screen
        diag("to Sony's player from Now Playing")
        if (!f || !cell) { sonyThere(); return }
        f.beforeScreen = panel
        f.afterScreen = cell
        f.start()
        if (!f.running) sonyThere()
    }
    // page move by Sony's component: "open", "close" or ""
    property string move: ""
    // Move end (like FrameWork), page in front if it came, gone if it went
    function faderEnded() {
        var m = move
        move = ""
        if (m === "close" && panel) panel.visible = false
        sonyThere()
        if (m === "open") {
            curtain.visible = false
            curtain.parent = home
        } else if (m === "close") {
            homeLater.restart()             // black for a while, like Sony putting Home up
        }
    }
    // Finish a cut short move at once (Sony's component has no stop)
    function stopMove() {
        if (move === "" || !fader) return
        var r = fader.resources
        for (var i = 0; i < r.length; i++)
            if (r[i].running === true && typeof r[i].complete === "function") r[i].complete()
        if (move !== "") faderEnded()
    }
    // Fade end (like FrameWork), the page goes, Sony stays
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

    /////////////////
    // Mini Player //
    /////////////////
    // If the network player has the output, then NetMiniBar covers Sony's
    property var miniBars: []
    property string miniLookedOn: ""     // not found there, don't look again on that screen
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
            // On Home, swipe up or title tap goes to the player screen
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

    ///////////
    // Pages //
    ///////////
    // Compile YouTube Music in the background after start-up
    property int warmDelay: 4000          // tests: 0 = none
    property var compiled: ({})           // file -> Component
    property real warmStart: 0
    property int warmMs: -1               // diag: background compile time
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
    // Page component (compiled before, compiling, or compiled now)
    function pageComponent(file, wait) {
        var c = compiled[file]
        if (c && (c.status === Component.Ready || (c.status === Component.Loading && wait))) return c
        c = Qt.createComponent(uiDir + file)
        if (c && (c.status === Component.Ready || c.status === Component.Loading)) keepComponent(file, c)
        return c
    }
    property var compiling: null          // makePanel: component still compiling
    property string madeNote: ""          // diag: how the page was made
    // Make the page or return the existing one
    function makePanel(key, wait) {
        var host = pageHost()
        compiling = null
        if (!panel || panelKey !== key) {
            var file = key === "dlna" ? "ReceiverPanel.qml" : key === "nfc" ? "NfcHomePage.qml" : "MusicPanel.qml"
            var t0 = Date.now()
            var comp = pageComponent(file, !!wait)
            if (comp && comp.status === Component.Loading) { compiling = comp; return false }
            var compileMs = Date.now() - t0
            if (panel) { panel.destroy(); panel = null }
            if (!comp || comp.status !== Component.Ready) {
                // diag too (Sony's app has no console)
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
            panel.closed.connect(function () { home.libraryTapped() })   // DLNA page's Library icon
            // page's own timings (cached Home, fresh, all artwork)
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
        var back = leaving                  // opened again as it goes, whole at once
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
    // If tapped while compiling, then open once ready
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
    // Page in with Sony's fade from Home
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
    // Diagnostics to the runtime folder (exported as sony_net-diag.txt)
    property string diagUrl: "file:///data/sony-peq/runtime/net-diag.txt"
    property string diagText: ""
    // errors only unless runtime/net-debug exists
    property bool diagOn: false
    property string diagFlagUrl: "file:///data/sony-peq/runtime/net-debug"
    function readDiagFlag() {
        var x = new XMLHttpRequest(), opened = false
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.HEADERS_RECEIVED) opened = true   // missing file skips it
            if (x.readyState === XMLHttpRequest.DONE && (opened || x.responseText.length > 0)) home.diagOn = true
        }
        x.open("GET", diagFlagUrl)
        x.send()
    }
    Component.onCompleted: readDiagFlag()
    // one line without the state lines (their walk costs 100-350 ms)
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
        // screen and the Library and Options catchers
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
    // Keep Sony's status and navigation bars visible
    property real navHeight: 0
    // given: the 1.5 s check's bar instead of a walk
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
            // Over Sony's Back button with its enabled image
            var img = placeCatcher(backCatcher, nav, "navi_back", 0, true, host)
            hideSonyImage(img)
            backCatcher.enabled = !dialogUp
            backCatcher.visible = true
            diagNav = "nav back image " + (img ? "found at " + backCatcher.x + "," + backCatcher.imageX + "/" + backCatcher.imageY : "not found (slot 0)")
        }
        placeLibraryCatcher()
    }
    // Library on Home closes the page, elsewhere Sony's button works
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
        // also while Sony waits under a Home page
        var homes = onHome || (soundStage === "ready" && soundFrom === "MusicPlayerTop")
        var over = isOpen && homes
        var nav = over ? currentNavigationBar() : null     // looked for only when needed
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
    // Library closes Home's page
    property bool closeWhenBack: false
    function libraryTapped() {
        // If Now Playing is in front, then Sony's slide down with the picture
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
    // Page to Home with Sony's fade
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
    // Fade to Home like Sony's Library-to-Home
    property bool leaving: false
    Rectangle {
        id: curtain
        objectName: "patchmanNetCurtain"
        color: "#000000"
        visible: false
        opacity: home.move === "open" ? 1 - homeHeld.opacity : 1    // Home fading out in pageIn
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
        if (move === "open") stopMove()     // Library while coming in, whole then out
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
    // hold the black until Sony is back on Home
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
        PauseAnimation { duration: 130 }          // black, like Sony putting Home up
        onRunningChanged: if (!running) home.endFade()
    }
    property string diagNav: ""
    // Wi-Fi page (ui/wifi/WifiPanel.qml), Back closes it first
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
        if (move === "open") stopMove()     // Sony left Home as the page came in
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
    // Back: panel's own layers first, then the panel (false if none open)
    function back() {
        if (soundStage === "shown") { soundBack(); return true }   // Back on Sony's sound effect
        if (!isOpen) return false
        if (wifiPage) { if (wifiPage.close()) closeWifi(); return true }
        if (panel.back()) {
            // Out to Home like Library (pageToHome)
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
