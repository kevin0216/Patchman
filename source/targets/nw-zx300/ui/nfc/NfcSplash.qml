import QtQuick 2.3
import "NfcText.js" as Tn
import "NfcTypes.js" as Types

// Full-screen splash when a reader reads the emulated card
Item {
    id: splash
    objectName: "patchmanNfcSplash"
    anchors.fill: parent
    // Sony's status bar and nav bar stay (as NetHome placePanel)
    property int statusBarHeight: 54
    property int navBarHeight: 72
    property int showMs: 3000
    property alias nfcState: nfc
    property bool shown: false
    property int seen: -1
    property string card: ""
    property string cardType: ""
    property int dismissals: 0          // tests
    property int covered: 0             // tests: reads not shown (Sony's USB page, or a screen above)
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property int screenWaitMs: 4000
    property bool waitingForScreen: false
    property double screenWaitUntil: 0
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false

    NfcState {
        id: nfc
        refreshOnStart: false
        // once a second while a card is emulated, slower otherwise
        interval: emulating ? 1000 : splash.screenLit ? 3000 : 10000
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
            splash.waitingForScreen = true                 // screen off, pmnfc wakes it
            splash.screenWaitUntil = Date.now() + splash.screenWaitMs
            screenPoll.restart()
        })
    }
    // true = backlight on, false = off, null = unknown (show at once)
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
                splash.waitingForScreen = false         // screen stayed off, no splash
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

    // Sony's USB-connected (MSC) page is up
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
    // Rectangle with a colour or gradient, or Image, at (x, y)
    function paints(item, x, y) {
        if (!item.visible || x < 0 || y < 0 || x >= item.width || y >= item.height) return false
        if (item.radius !== undefined && item.border !== undefined && item.color !== undefined)
            return !!item.gradient || item.color.a > 0.5
        return (item.fillMode !== undefined || item.horizontalTileMode !== undefined) && item.status === Image.Ready
    }

    // First painting item above the splash at its panel's middle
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
    // Only look into items containing the point, or with no size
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
    // Badge: after the fade the circle pops in, then the check draws itself
    SequentialAnimation {
        id: tick
        PropertyAction { target: badge; property: "scale"; value: 0 }
        PropertyAction { target: check; property: "progress"; value: 0 }
        PauseAnimation { duration: 120 }
        NumberAnimation { target: badge; property: "scale"; to: 1; duration: 280; easing.type: Easing.OutBack }
        NumberAnimation { target: check; property: "progress"; to: 1; duration: 260; easing.type: Easing.OutCubic }
    }

    // Sony's current Back image, for the pressed image to cover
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
        MouseArea { anchors.fill: parent }      // screen under it takes no touches meanwhile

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
                // Check badge at the mark's lower right, in the card colour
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

    // Sony's Back button closes the splash instead of going back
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
