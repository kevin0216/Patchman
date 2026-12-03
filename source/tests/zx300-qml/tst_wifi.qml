import QtQuick 2.3
import QtTest 1.0
import "wifi"
import "topbar"
import "i18n/Tr.js" as Tr
import "wifi/WifiText.js" as WifiText

// Host test for the ZX300 Wi-Fi QML (r14): WifiState, the Settings row, the Wi-Fi page, the
// top-bar icon, and FULL inside the battery. Run from the fixture prepare-wifi.py writes, with
// QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1 (Qt 5.15). wifid is played by files.
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    // Sony's window gives every screen this object (resource 0x611889).
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464" })
        property var bgcolor: ({ D1: "#000000" })
    }

    function put(name, text) {
        var x = new XMLHttpRequest()
        x.open("PUT", dir + name)
        x.send(text)
    }
    property var files: ({})
    function fetch(name) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState === XMLHttpRequest.DONE) { var f = files; f[name] = x.responseText; files = f }
        }
        x.open("GET", dir + name + "?r=" + Date.now())
        x.send()
    }
    function findAll(item, name, out) {
        out = out || []
        if (!item) return out
        if (item.objectName === name && out.indexOf(item) < 0) out.push(item)
        var kids = item.children || []
        for (var i = 0; i < kids.length; i++) findAll(kids[i], name, out)
        if (item.contentItem) findAll(item.contentItem, name, out)
        return out
    }
    function hexOf(s) {
        var h = ""
        for (var i = 0; i < s.length; i++) h += ("0" + s.charCodeAt(i).toString(16)).slice(-2)
        return h
    }
    function net(name, level, security, saved, current) {
        return {ssid: name, hex: hexOf(name), signal: -50, level: level, security: security, saved: saved, current: current}
    }
    function wifiJson(phase, extra) {
        var s = {installed: true, enabled: phase !== "off", state: phase, wpa: "", busy: "", message: "",
                 ssid: phase === "connected" ? "Home" : "", hex: phase === "connected" ? hexOf("Home") : "",
                 signal: -58, level: 3, ip: phase === "connected" ? "10.0.0.160" : "", scanning: false,
                 networks: [net("Home", 3, "wpa2", true, phase === "connected"), net("Cafe", 2, "open", false, false),
                            net("Office", 4, "wpa2", false, false), net("Lab", 1, "wpa2", true, false)],
                 saved: [{ssid: "Home", hex: hexOf("Home")}, {ssid: "Lab", hex: hexOf("Lab")}]}
        for (var k in extra) s[k] = extra[k]
        return JSON.stringify(s) + "\n"
    }

    Component { id: stateComponent; WifiState { interval: 200 } }
    Component { id: panelComponent; WifiPanel { width: 480; height: 692 } }
    Component { id: glyphComponent; WifiGlyph { } }
    Component { id: batteryComponent; BatteryIndicator { compactMode: true } }
    Component { id: rowsComponent; WifiRows { } }
    QtObject {
        id: fakeSettings
        property bool opened: false
        function openWifiPanel() { opened = true }
        function onReleased() { }
        function pressedYPosition(y) { }
        function movingYPosition(y) { }
    }
    QtObject {
        id: fakeBattery
        property bool available: true
        property int percent: 100
        property bool full: true
        property bool charging: false
        property bool screenOn: true
        function acquire() { }
        function release() { }
    }

    TestCase {
        name: "Wifi"
        when: windowShown

        function test_1_state_file() {
            put("wifi.json", wifiJson("connected", {}))
            var s = stateComponent.createObject(root, {stateUrl: dir + "wifi.json", commandUrl: dir + "unused"})
            tryCompare(s, "phase", "connected", 3000)
            compare(s.summary, "Home")
            compare(s.level, 3)
            compare(s.networks.length, 4)
            verify(s.isSaved(hexOf("Lab")))
            verify(!s.isSaved(hexOf("Cafe")))
            put("wifi.json", wifiJson("connecting", {ssid: "Lab"}))
            tryCompare(s, "summary", "Connecting to Lab…", 3000)
            put("wifi.json", wifiJson("off", {enabled: false}))
            tryCompare(s, "summary", "Off", 3000)
            s.destroy()
        }

        function test_2_page_actions() {
            put("wifi.json", wifiJson("connected", {}))
            var p = panelComponent.createObject(root, {wifiDir: dir})
            tryVerify(function() { return findChild(p, "patchmanWifiNetwork3") !== null }, 4000)
            var nets = JSON.parse(wifiJson("connected", {})).networks
            compare(p.rowStatus(nets[0]), "Connected")
            compare(p.rowStatus(nets[1]), "Open")
            compare(p.rowStatus(nets[2]), "WPA2")          // r42: the security, as wifid reads it
            compare(p.rowStatus(nets[3]), "Saved")
            // r40: the "5" on the connected network's icon only, on 5 GHz
            var fives = findAll(p, "patchmanWifiFive")
            verify(fives.length >= 4)
            for (var f = 0; f < fives.length; f++) verify(!fives[f].visible)
            put("wifi.json", wifiJson("connected", {freq: 5180}))
            tryVerify(function () { return findAll(p, "patchmanWifiFive").filter(function (m) { return m.visible }).length === 1 }, 4000)
            put("wifi.json", wifiJson("connected", {}))
            tryVerify(function () { return findAll(p, "patchmanWifiFive").filter(function (m) { return m.visible }).length === 0 }, 4000)
            // An open network joins at once; a saved one connects.
            p.choose(nets[1])
            p.choose(nets[3])
            // A secured one asks for the password on Sony's keyboard; Back closes the keyboard first.
            p.choose(nets[2])
            verify(p.ime !== null)
            compare(p.ime.imeType, "English")
            compare(p.ime.inputTitle, "Office")
            verify(!p.close())
            verify(p.ime === null)
            p.choose(nets[2])
            p.ime.okButtonClicked("short")
            verify(p.ime === null)
            compare(p.shownMessage, "A Wi-Fi password is 8 to 63 characters.")
            p.choose(nets[2])
            p.ime.okButtonClicked("password123")
            // The network the player is on: Forget, behind a confirmation that Back also closes.
            p.choose(nets[0])
            verify(p.forgetTarget !== null)
            verify(!p.close())
            verify(p.forgetTarget === null)
            p.choose(nets[0])
            findChild(p, "patchmanWifiForgetOk").clicked()
            verify(p.forgetTarget === null)
            verify(p.close())
            // The commands, one file each, in order.
            // (r45: first the scan the page asks for as it opens, once)
            tryVerify(function() { fetch("cmd.0"); fetch("cmd.1"); fetch("cmd.2"); fetch("cmd.3"); fetch("cmd.4")
                                   return files["cmd.4"] !== undefined && files["cmd.4"].length > 0 }, 4000)
            compare(files["cmd.0"], "scan\n")
            compare(files["cmd.1"], "join\n" + hexOf("Cafe") + "\n\n")
            compare(files["cmd.2"], "connect\n" + hexOf("Lab") + "\n")
            compare(files["cmd.3"], "join\n" + hexOf("Office") + "\npassword123\n")
            compare(files["cmd.4"], "forget\n" + hexOf("Home") + "\n")
            p.destroy()
        }

        function test_3_switch_and_empty_states() {
            put("wifi.json", wifiJson("off", {enabled: false, networks: []}))
            put("cmd.0", "")
            var p = panelComponent.createObject(root, {wifiDir: dir})
            var sw = findChild(p, "patchmanWifiSwitch")
            tryCompare(sw, "checked", false, 4000)
            verify(findChild(p, "patchmanWifiNetwork0") === null)
            // r45: opened with Wi-Fi off: no scan; Wi-Fi on: the page's scan then, once
            wait(300)
            fetch("cmd.0")
            tryVerify(function () { return files["cmd.0"] === "" }, 2000, "no scan with Wi-Fi off: " + files["cmd.0"])
            put("wifi.json", wifiJson("connected", {}))
            tryVerify(function () { fetch("cmd.0"); return files["cmd.0"] === "scan\n" }, 4000)
            verify(p.scannedOnOpen)
            p.destroy()
        }

        function test_4_top_bar_icon() {
            put("wifi.json", wifiJson("connected", {level: 2}))
            var g = glyphComponent.createObject(root, {wifiDir: dir, imagePath: Qt.resolvedUrl("images/")})
            tryCompare(g, "visible", true, 7000)
            verify(String(findChild(g, "compactWifiImage").source).indexOf("level_2.png") > 0)
            verify(g.width > 0)
            // r40: on 5 GHz, a "5" at the icon's lower right (its bottom on the dot's, row 24; its right
            // edge at the ink's, column 34 of the image: the glyph's last); not on 2.4 GHz
            var five = findChild(g, "patchmanWifiFive")
            verify(!five.visible)
            put("wifi.json", wifiJson("connected", {level: 2, freq: 5805}))
            tryCompare(five, "visible", true, 7000)
            var digit = findChild(five, "patchmanWifiFiveText")
            compare(digit.text, "5")
            compare(Math.round(digit.y + digit.baselineOffset), 25)
            compare(Math.round(digit.x + digit.paintedWidth), 36)
            var right = digit.mapToItem(g, digit.paintedWidth, 0).x
            verify(right >= g.width - 1 && right <= g.width + 1, "right edge " + right + " of " + g.width)
            compare(g.width, 21)                    // (the glyph keeps its width)
            put("wifi.json", wifiJson("connected", {level: 2, freq: 2437}))
            tryCompare(five, "visible", false, 7000)
            put("wifi.json", wifiJson("on", {}))
            tryCompare(g, "visible", false, 7000)
            compare(g.width, 0)
            g.destroy()
        }

        function test_5_battery_full_inside() {
            var b = batteryComponent.createObject(root, {batteryModel: fakeBattery})
            compare(findChild(b, "batteryPercentText").text, "FULL")
            verify(findChild(b, "batteryFullLabel") === null)
            fakeBattery.full = false
            fakeBattery.percent = 87
            compare(findChild(b, "batteryPercentText").text, "87%")
            b.destroy()
        }

        function test_6_settings_rows() {
            put("wifi.json", wifiJson("connected", {}))
            var r = rowsComponent.createObject(root, {wifiDir: dir})
            r.attach(fakeSettings)
            var wifiRow = findChild(r, "patchmanWifiRow")
            tryCompare(wifiRow, "description", "Home", 4000)
            wifiRow.clicked()
            verify(fakeSettings.opened)
            put("wifi.json", wifiJson("off", {enabled: false}))
            tryCompare(wifiRow, "description", "Off", 5000)
            r.destroy()
        }

        // r36: Settings ▸ Wi-Fi in Sony's language, and wifid's English messages translated
        function test_7_languages() {
            Tr.force("ja")
            put("wifi.json", wifiJson("off", {enabled: false}))
            var r = rowsComponent.createObject(root, {wifiDir: dir})
            var wifiRow = findChild(r, "patchmanWifiRow")
            tryCompare(wifiRow, "description", "オフ", 5000)
            compare(WifiText.tm("Could not connect. Check the password."), "接続できませんでした。パスワードを確認してください。")
            compare(WifiText.t("Forget %1?", "Home"), "Home を削除しますか？")
            r.destroy()
            Tr.force("zh_TW")
            compare(WifiText.t("Search networks"), "搜尋網路")
            compare(WifiText.tm("Something new"), "Something new")
            Tr.force("")
        }

        // r37: Settings is built before Sony's translator loads; the row's description (the
        // state's summary) follows the language when viewstyle.empty_string tells it to
        function test_8_language_arrives_later() {
            Tr.force("")
            put("wifi.json", wifiJson("off", {enabled: false}))
            var r = rowsComponent.createObject(root, {wifiDir: dir})
            var wifiRow = findChild(r, "patchmanWifiRow")
            tryCompare(wifiRow, "description", "Off", 5000)
            Tr.force("ja")
            root.viewstyle.empty_stringChanged()
            compare(wifiRow.description, "オフ")
            compare(wifiRow.title, "Wi-Fi")
            r.destroy()
            Tr.force("")
        }

        // r41: quick reads (700 ms) for a while after a command (until r41 never: the time did not
        // fit in an int); the lists assigned again only when they change (the signal alone moves)
        function test_9_quick_reads_and_lists() {
            put("wifi.json", wifiJson("connected", {}))
            var s = stateComponent.createObject(root, {stateUrl: dir + "wifi.json", commandUrl: dir + "cmd-quick", interval: 5000, fastFor: 1500})
            tryCompare(s, "phase", "connected", 3000)
            var nets = s.networks, changes = 0
            s.networksChanged.connect(function () { changes++ })
            verify(!s.fast)
            s.scan()
            verify(s.fast)
            wait(100)                                 // (the read the command starts at once)
            put("wifi.json", wifiJson("connected", {signal: -61}))
            tryCompare(s, "signal", -61, 1200)        // a quick read: the interval is 5 s
            verify(s.networks === nets)
            compare(changes, 0)
            tryCompare(s, "fast", false, 3000)
            put("wifi.json", wifiJson("connected", {networks: [net("Home", 3, "wpa2", true, true)]}))
            s.scan()
            tryVerify(function () { return s.networks.length === 1 }, 2000)
            compare(changes, 1)
            s.destroy()
        }

        // r41: hidden readers stop: the Settings rows while Settings is hidden (shown again: read at
        // once), the top-bar icon while its header is hidden (pollActive), not as the icon hides
        function test_10_hidden_readers_stop() {
            put("wifi.json", wifiJson("connected", {}))
            var r = rowsComponent.createObject(root, {wifiDir: dir})
            var st = findChild(r, "patchmanWifiState")
            st.interval = 200
            tryCompare(st, "phase", "connected", 4000)
            verify(st.active)
            r.visible = false
            verify(!st.active)
            put("wifi.json", wifiJson("off", {enabled: false}))
            wait(700)
            compare(st.phase, "connected")
            r.visible = true
            tryCompare(st, "phase", "off", 1000)
            r.destroy()
            put("wifi.json", wifiJson("on", {}))
            var g = glyphComponent.createObject(root, {wifiDir: dir, imagePath: Qt.resolvedUrl("images/")})
            var gs = findChild(g, "patchmanWifiState")
            tryCompare(gs, "phase", "on", 4000)
            verify(gs.active && !g.visible)
            g.pollActive = false
            verify(!gs.active)
            g.destroy()
        }

        // r42: WPA3. The driver joins a WPA2/WPA3 mixed-mode network over WPA2 and cannot join a
        // WPA3-only one, Enhanced Open, WEP or (from this page) enterprise: the row says so, a tap
        // shows why in a popup (wrapped, translated) and sends wifid nothing; Back and OK close it
        function test_11_security() {
            Tr.force("")
            var list = [net("Mixed", 3, "wpa2wpa3", false, false), net("Only3", 3, "wpa3", false, false),
                        net("Owe", 2, "owe", false, false), net("Corp", 2, "eap", false, false),
                        net("CorpSaved", 2, "eap", true, false), net("Old", 1, "wep", false, false),
                        net("Odd", 1, "other", false, false), net("Wpa1", 1, "wpa", false, false),
                        net("Was3", 2, "wpa3", true, false), net("Home", 3, "wpa2", true, true)]
            put("sec-wifi.json", wifiJson("connected", {networks: list}))
            var p = panelComponent.createObject(root, {wifiDir: dir + "sec-"})
            tryVerify(function() { return findChild(p, "patchmanWifiNetwork9") !== null }, 4000)
            var labels = list.map(function (n) { return p.rowStatus(n) })
            compare(labels, ["WPA2/WPA3", "WPA3 (not supported)", "Enhanced Open (not supported)",
                             "Enterprise (not supported)", "Saved", "WEP (not supported)", "Not supported",
                             "WPA", "WPA3 (not supported)", "Connected"])
            var st = findChild(p, "patchmanWifiState")
            var popup = findChild(p, "patchmanWifiInfo")
            verify(!popup.visible)
            // WPA3 only: the reason, no keyboard, no command
            p.choose(list[1])
            verify(popup.visible)
            verify(p.ime === null)
            compare(findChild(p, "patchmanWifiInfoText").text,
                    "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode.")
            compare(findChild(p, "patchmanWifiInfoText").wrapMode, Text.WordWrap)
            verify(!p.close())                       // Back closes the popup first
            verify(!popup.visible)
            p.choose(list[2])
            compare(findChild(p, "patchmanWifiInfoText").text, "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi.")
            findChild(p, "patchmanWifiInfoOk").clicked()
            verify(!popup.visible)
            p.choose(list[3]); compare(p.info, "Enterprise (802.1X) networks, which need a user name, are not supported."); p.info = ""
            p.choose(list[5]); compare(p.info, "WEP networks are not supported."); p.info = ""
            p.choose(list[6]); compare(p.info, "This network's security is not supported by this Walkman's Wi-Fi."); p.info = ""
            p.choose(list[8]); compare(p.info, "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode.")
            p.info = ""
            compare(st.sequence, 1)                  // nothing was sent to wifid but the opening's scan (r45)
            // mixed mode asks for the password as WPA2 does; an enterprise network saved by hand connects
            p.choose(list[0])
            verify(p.ime !== null)
            compare(p.ime.inputTitle, "Mixed")
            p.ime.okButtonClicked("password123")
            p.choose(list[4])
            verify(!popup.visible)
            tryVerify(function() { fetch("sec-cmd.0"); fetch("sec-cmd.1"); fetch("sec-cmd.2")
                                   return files["sec-cmd.2"] !== undefined && files["sec-cmd.2"].length > 0 }, 4000)
            compare(files["sec-cmd.0"], "scan\n")
            compare(files["sec-cmd.1"], "join\n" + hexOf("Mixed") + "\npassword123\n")
            compare(files["sec-cmd.2"], "connect\n" + hexOf("CorpSaved") + "\n")
            // Traditional Chinese and Japanese: the labels, the popup, and wifid's refusal as it arrives
            Tr.force("zh_TW")
            compare(p.rowStatus(list[1]), "WPA3（不支援）")
            compare(p.rowStatus(list[0]), "WPA2/WPA3")
            p.choose(list[1])
            root.viewstyle.empty_stringChanged()
            compare(findChild(p, "patchmanWifiInfoText").text, "這台 Walkman 的 Wi-Fi 不支援僅限 WPA3 的網路；請將路由器設為 WPA2/WPA3 混合模式。")
            p.info = ""
            Tr.force("ja")
            compare(p.rowStatus(list[2]), "Enhanced Open（非対応）")
            compare(p.rowStatus(list[3]), "エンタープライズ（非対応）")
            compare(WifiText.tm("WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode."),
                    "この Walkman の Wi-Fi は WPA3 のみのネットワークに対応していません。ルーターを WPA2/WPA3 混在モードに設定してください。")
            compare(WifiText.t("OK"), "OK")
            Tr.force("")
            p.destroy()
        }
    }
}
