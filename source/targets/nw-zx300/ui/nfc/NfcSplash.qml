import QtQuick 2.3
import "NfcText.js" as Tn
import "NfcTypes.js" as Types

// NW-ZX300 port r45 (owner: "Add a full splash screen for 3 seconds (preserving navbar and status
// bar) when NFC is scanned by other readers, and can be dismissed with back button"): when another
// reader reads the card the Walkman emulates, the whole screen between Sony's status bar and its
// navigation bar shows it for 3 s: the NFC mark, "Card read", and the card (its name, its type's
// mark and name). Sony's Back button closes it sooner; touches on it reach nothing under it.
// A read is the shim's (native/nfcemu.cpp: a run of answered commands, a new one after 2 s without
// any; the reader's own Polling is answered by the controller and is not one), counted by pmnfc in
// state.json "reads". Loaded by the power menu (ui/net/PowerMenu.qml), which Sony's main window
// loads over every screen, so it shows over whichever screen is up. A count from before it first
// read the state is not shown; a count that went back (NfcService started again) starts over.
// A read with the screen off (owner: "when screen is off, wake it up and show that screen", "only when
// keep emulating while screen is off is enabled"): pmnfc wakes the screen (a press of the power
// button) when Emulate with screen off is on; the splash waits for the screen to light (the
// backlight, read as the cassette reads it) and then shows for its 3 s; a screen that stays off
// (4 s) drops it.
// Not over Sony's USB-connected page (r45, owner: "Don't show splash over USB-connected page"): a read
// while that page is what the screen shows (Sony's MSC page, which comes up while a computer is
// connected), or while one of Sony's screens is drawn above the splash, shows nothing, then or after.
Item {
    id: splash
    objectName: "patchmanNfcSplash"
    anchors.fill: parent
    // Sony's status bar above and navigation bar below stay (the network player's page leaves the
    // same: NetHome placePanel)
    property int statusBarHeight: 54
    property int navBarHeight: 72
    property int showMs: 3000
    property alias nfcState: nfc
    property bool shown: false
    property int seen: -1
    property string card: ""
    property string cardType: ""
    property int dismissals: 0          // (tests)
    property int covered: 0             // (tests) reads not shown: Sony's USB page, or a screen above
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property int screenWaitMs: 4000
    property bool waitingForScreen: false
    property double screenWaitUntil: 0

    NfcState {
        id: nfc
        refreshOnStart: false
        // (a second a look while a card is emulated: the splash comes within about a second of
        // the read; slower otherwise)
        interval: emulating ? 1000 : 3000
        onApplied: splash.check()
    }

    function check() {
        var n = nfc.reads
        if (seen < 0 || n < seen) { seen = n; console.log("patchman: nfc splash: reads " + n); return }
        if (n === seen) return
        seen = n
        console.log("patchman: nfc splash: a read (" + n + ")")
        readScreen(function (on) {
            if (on !== false) { splash.show(); return }
            splash.waitingForScreen = true                 // the screen is off: pmnfc wakes it
            splash.screenWaitUntil = Date.now() + splash.screenWaitMs
            screenPoll.restart()
        })
    }
    // true: the backlight is on; false: off; null: not known (the splash shows at once)
    function readScreen(done) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var v = xhr.responseText.replace(/^\s+|\s+$/g, "")
            done(/^\d+$/.test(v) ? Number(v) > 0 : null)
        }
        xhr.open("GET", brightnessUrl + "?r=" + Date.now())
        xhr.send()
    }
    Timer {
        id: screenPoll
        interval: 150
        repeat: true
        onTriggered: splash.readScreen(function (on) {
            if (!splash.waitingForScreen) return
            if (on !== false) {
                splash.waitingForScreen = false
                screenPoll.stop()
                splash.show()
            } else if (Date.now() > splash.screenWaitUntil) {
                splash.waitingForScreen = false         // the screen stayed off: no splash
                screenPoll.stop()
            }
        })
    }
    function show() {
        var c = coveredBy()
        if (c) {
            covered++
            console.log("patchman: nfc splash: under " + String(c) + (c.objectName ? " " + c.objectName : "") + ": not shown")
            return
        }
        if (onUsbPage()) {
            covered++
            console.log("patchman: nfc splash: Sony's USB-connected page is up: not shown")
            return
        }
        reveal()
    }
    function reveal() {
        card = nfc.activeCard
        var t = ""
        for (var i = 0; i < nfc.cards.length; i++) if (nfc.cards[i].name === card) t = nfc.cards[i].type || ""
        cardType = t
        findBack()
        shown = true
        hide.restart()
        tick.restart()
        console.log("patchman: nfc splash: shown")
    }

    // Sony's USB-connected page (its MSC page: MSCWindow.qml, MSC.qml, its picture
    // ic_usb_connecting_msc_off.png) is up: one of its items is shown, below the splash, where that
    // page has its picture (the middle, 235 px down). Sony's pages draw with items of their own (not
    // a Rectangle or Image there), so what is shown is looked for by what it is, not by what it paints;
    // Sony hides a page another is opened over.
    function onUsbPage() {
        var x = width / 2, y = 235, a = splash, budget = { n: 0 }, seen = []
        while (a.parent) {
            var k = a.parent.children, mine = -1, i
            for (i = 0; i < k.length; i++) if (k[i] === a) { mine = i; break }
            for (i = 0; i < k.length; i++) {
                var s = k[i]
                if (i === mine || s.z > a.z || (s.z === a.z && i > mine)) continue
                var q = splash.mapToItem(s, x, y)
                if (mscAt(s, q.x, q.y, 0, budget, seen)) return true
            }
            a = a.parent
        }
        console.log("patchman: nfc splash: no USB page (" + (seen.length ? seen.join(" ") : "nothing") + ")")
        return false
    }
    function mscAt(item, x, y, depth, budget, seen) {
        if (!item || !item.visible || item.opacity < 0.05 || depth > 40 || ++budget.n > 4000) return false
        if (!(x >= 0 && y >= 0 && x < item.width && y < item.height) && (item.width > 0 || item.height > 0)) return false
        var name = String(item)
        if (name.indexOf("MSC") === 0) return true
        if (item.source !== undefined && String(item.source).indexOf("ic_usb_connecting_msc") >= 0) return true
        if (name.indexOf("_QMLTYPE_") > 0 && seen.length < 16) seen.push(name.split("_QMLTYPE_")[0])
        var k = item.children
        for (var i = 0; i < k.length; i++) {
            var q = item.mapToItem(k[i], x, y)
            if (mscAt(k[i], q.x, q.y, depth + 1, budget, seen)) return true
        }
        return false
    }
    // a Rectangle with a colour or gradient, or an Image with its picture, at (x, y)
    function paints(item, x, y) {
        if (!item.visible || x < 0 || y < 0 || x >= item.width || y >= item.height) return false
        if (item.radius !== undefined && item.border !== undefined && item.color !== undefined)
            return !!item.gradient || item.color.a > 0.5
        return (item.fillMode !== undefined || item.horizontalTileMode !== undefined) && item.status === Image.Ready
    }

    // What paints above the splash at the middle of its panel: the first item, in what Sony's window
    // draws after the splash (a later sibling of the splash or of an item it is in, or one with a
    // higher z), that is a Rectangle with a colour or an Image with a picture there; null for none.
    // Transparent items (a full-screen Item holding Sony's bars) are looked through.
    function coveredBy() {
        var x = width / 2, y = statusBarHeight + (height - statusBarHeight - navBarHeight) / 2
        var a = splash, budget = { n: 0 }
        while (a.parent) {
            var k = a.parent.children, mine = -1, i
            for (i = 0; i < k.length; i++) if (k[i] === a) { mine = i; break }
            for (i = k.length - 1; i >= 0; i--) {
                var s = k[i]
                if (i === mine || s.z < a.z || (s.z === a.z && i < mine)) continue
                var q = splash.mapToItem(s, x, y)
                var hit = paintsAt(s, q.x, q.y, 0, budget)
                if (hit) return hit
            }
            a = a.parent
        }
        return null
    }
    // Only items with the point inside are looked into (as a touch finds its item), and those of no
    // size (a Loader or holder sized by nothing, its content placed on its own): Sony's window has
    // thousands of items, most of them elsewhere on the screen.
    function paintsAt(item, x, y, depth, budget) {
        if (!item || !item.visible || item.opacity < 0.05 || depth > 40 || ++budget.n > 4000) return null
        var inside = x >= 0 && y >= 0 && x < item.width && y < item.height
        if (!inside && (item.width > 0 || item.height > 0)) return null
        if (inside && paints(item, x, y)) return item
        var k = item.children
        for (var i = k.length - 1; i >= 0; i--) {
            var q = item.mapToItem(k[i], x, y)
            var hit = paintsAt(k[i], q.x, q.y, depth + 1, budget)
            if (hit) return hit
        }
        return null
    }
    function dismiss() {
        if (!shown) return
        shown = false
        hide.stop()
        dismissals++
    }
    Timer { id: hide; interval: splash.showMs; onTriggered: splash.shown = false }
    // the badge: after the splash's fade, the circle pops in, then the check draws itself
    SequentialAnimation {
        id: tick
        PropertyAction { target: badge; property: "scale"; value: 0 }
        PropertyAction { target: check; property: "progress"; value: 0 }
        PauseAnimation { duration: 120 }
        NumberAnimation { target: badge; property: "scale"; to: 1; duration: 280; easing.type: Easing.OutBack }
        NumberAnimation { target: check; property: "progress"; to: 1; duration: 260; easing.type: Easing.OutCubic }
    }

    // Sony's Back image on the navigation bar now (the lowest shown one), so the pressed image
    // covers it exactly; none found: no pressed image (Back still closes the splash)
    property real backX: -1
    property real backY: -1
    function findBack() {
        backX = -1; backY = -1
        var root = splash
        while (root.parent) root = root.parent
        var best = null, bestY = -1, count = 0
        var walk = function (item, depth) {
            if (!item || depth > 16 || count > 4000 || !item.visible || item.opacity === 0 || item === splash) return
            count++
            if (item.source !== undefined && String(item.source).indexOf("btn_navi_back_") >= 0 && item.width > 0) {
                var g = item.mapToItem(splash, 0, 0)
                if (g.y > bestY) { best = item; bestY = g.y; backX = g.x; backY = g.y }
            }
            var k = item.children
            for (var i = 0, n = k.length; i < n; i++) walk(k[i], depth + 1)
        }
        walk(root, 0)
    }

    Rectangle {
        id: panel
        objectName: "patchmanNfcSplashPanel"
        x: 0
        y: splash.statusBarHeight
        width: splash.width
        height: splash.height - splash.statusBarHeight - splash.navBarHeight
        color: viewstyle.bgcolor.D1
        opacity: splash.shown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
        MouseArea { anchors.fill: parent }      // the screen under it takes no touches meanwhile

        Column {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -20
            width: parent.width - 40
            spacing: 0
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: mark.width
                height: mark.height
                Image { id: mark; source: "images/nfc_large.png" }
                // r45 (owner: "add a small check mark with circle background animation in right lower
                // of NFC icon for that splash screen"): a badge on the mark's lower right, in the
                // card emulator's colour for the emulated card (its page's Y1), ringed with the
                // background so the mark's lines stop at it; it pops in, then its check draws itself
                Rectangle {
                    id: badge
                    objectName: "patchmanNfcSplashBadge"
                    width: 50
                    height: 50
                    radius: width / 2
                    x: mark.width - width * 0.62
                    y: mark.height - height * 0.62
                    color: viewstyle.textcolor.Y1
                    border { width: 4; color: viewstyle.bgcolor.D1 }
                    antialiasing: true
                    scale: 0
                    Canvas {
                        id: check
                        objectName: "patchmanNfcSplashCheck"
                        anchors.fill: parent
                        property real progress: 0          // how much of the check is drawn (0-1)
                        property color ink: viewstyle.bgcolor.D1
                        onProgressChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d")
                            c.clearRect(0, 0, width, height)
                            if (progress <= 0) return
                            var x0 = width * 0.29, y0 = height * 0.52, x1 = width * 0.44, y1 = height * 0.67,
                                x2 = width * 0.72, y2 = height * 0.37
                            var a = Math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0))
                            var b = Math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1))
                            var d = progress * (a + b)
                            c.strokeStyle = ink
                            c.lineWidth = 5
                            c.lineCap = "round"
                            c.lineJoin = "round"
                            c.beginPath()
                            c.moveTo(x0, y0)
                            if (d <= a) {
                                c.lineTo(x0 + (x1 - x0) * d / a, y0 + (y1 - y0) * d / a)
                            } else {
                                c.lineTo(x1, y1)
                                c.lineTo(x1 + (x2 - x1) * (d - a) / b, y1 + (y2 - y1) * (d - a) / b)
                            }
                            c.stroke()
                        }
                    }
                }
            }
            Item { width: 1; height: 36 }
            Text {
                objectName: "patchmanNfcSplashTitle"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: Tn.t("Card read") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font { family: viewstyle.font_family; pixelSize: viewstyle.textsize.LL; weight: Font.Light }
                wrapMode: Text.WordWrap
            }
            Item { width: 1; height: 20; visible: splash.card !== "" }
            Text {
                objectName: "patchmanNfcSplashCard"
                width: parent.width
                visible: splash.card !== ""
                horizontalAlignment: Text.AlignHCenter
                text: splash.card
                color: viewstyle.textcolor.L1
                font { family: viewstyle.font_family; pixelSize: viewstyle.textsize.L }
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Item { width: 1; height: 12; visible: typeRow.visible }
            Row {
                id: typeRow
                objectName: "patchmanNfcSplashType"
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 10
                visible: Types.label(splash.cardType) !== ""
                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    source: Types.logo(splash.cardType)
                    visible: source != ""
                    sourceSize.height: 40
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Tn.t(Types.label(splash.cardType)) + viewstyle.empty_string
                    color: viewstyle.textcolor.L2
                    font { family: viewstyle.font_family; pixelSize: viewstyle.textsize.M }
                }
            }
        }
    }

    // Sony's Back button (the navigation bar's first slot): closes the splash instead of going back
    MouseArea {
        id: back
        objectName: "patchmanNfcSplashBack"
        x: 0
        y: splash.height - splash.navBarHeight
        width: 120
        height: splash.navBarHeight
        visible: splash.shown
        onClicked: splash.dismiss()
        Image {
            source: "qrc:/btn_navi_back_pressed.png"
            visible: back.pressed && splash.backX >= 0
            x: splash.backX - back.x
            y: splash.backY - back.y
        }
    }
}
