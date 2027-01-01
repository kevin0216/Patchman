import QtQuick 2.3
import QtTest 1.0
import "usbdac"
import "i18n/Tr.js" as Tr
import "usbdac/UsbDacText.js" as T
import "usbdac/UsbDacShared.js" as S

// Patchman's part of Sony's USB DAC screen test
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property var bgcolor: ({ D1: "#000000" })
        property var textcolor: ({ L1: "#ffffff", L2: "#989898" })
        property var textsize: ({ LL: 36, L: 26, S: 22, SS: 20 })
    }

    function put(name, text) { var x = new XMLHttpRequest(); x.open("PUT", dir + name); x.send(text) }
    property var files: ({})
    function fetch(name) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState === XMLHttpRequest.DONE) { var f = files; f[name] = x.responseText; files = f }
        }
        x.open("GET", dir + name + "?r=" + Date.now())
        x.send()
    }

    // ======================================================================================== //
    //   Stand-ins
    // Stand-in for Sony's USB DAC screen (resource 0x679458)
    Item {
        id: page
        anchors.fill: parent
        property string streamingInfo: ""
        property var lastLevel: null
        property var lastHold: null
        property int updates: 0
        // As patched: Sony's updates skipped while pmMeter
        property bool pmMeter: false
        function pmFrameUpdate(level, hold) { lastLevel = level; lastHold = hold; updates++ }
        function frameUpdate(level, hold) { if (!pmMeter) { lastLevel = level; lastHold = hold; updates++ } }
        Item { id: title; y: 0; width: 480; height: 90 }
    }

    // Stand-in for Sony's sound settings switch panel (0x5fc962)
    Item {
        id: panel
        visible: true
        property bool is_direct_sound: false
        property bool is_enable_direct_sound: true
        property int asked: 0
        // Sony's C++ answers by changing its setting
        signal directSoundChanged(bool srcDirectEnable)
        onDirectSoundChanged: { asked++; is_direct_sound = srcDirectEnable }
        Item {
            id: directSound
            property bool checked: panel.is_direct_sound
            enabled: panel.is_enable_direct_sound
            // Sony's SCmnSwitchButton: drawn on only while checked and enabled
            Item {
                id: innerSwitch
                property url grooveDisabledUrl: "qrc:/x.png"
                property bool checked: directSound.checked && directSound.enabled
            }
        }
        onIs_direct_soundChanged: directSound.checked = panel.is_direct_sound
        UsbDacDirect {
            id: lock
            url: root.dir + "state"
            saveUrl: root.dir + "usb-dac-srcdirect.txt"
            Component.onCompleted: attach(panel, directSound)
        }
    }

    // Stand-in for Settings' Direct Source row (resource 0x649c14)
    Item {
        id: settings
        property bool isSourceDirectOn: false
        property bool is_usb_audio_connect: false
        property bool pmLlOn: pmLl.item ? pmLl.item.on : false
        Item {
            id: directRow
            property bool checked: settings.isSourceDirectOn || settings.pmLlOn
            enabled: !settings.is_usb_audio_connect && !settings.pmLlOn
            property bool checkboxHideWhenDisabled: !settings.pmLlOn
        }
        Loader {
            id: pmLl
            sourceComponent: Component { UsbDacDirect { url: root.dir + "state" } }
        }
    }

    // USB DAC Settings > Direct Mode route and saved choice
    UsbDacSettingRow {
        id: modeRow
        routeUrl: root.dir + "mode-route"
        saveUrl: root.dir + "mode-save.txt"
    }

    UsbDacPage {
        id: pm
        meterUrl: root.dir + "meter"
        routeUrl: root.dir + "route"
        saveUrl: root.dir + "usb-dac.txt"
        brightnessUrl: root.dir + "brightness"
        page: page
        titleItem: title
    }

    // |sample| for a level in dBFS
    function peak(db) { return Math.round(2147483647 * Math.pow(10, db / 20)) }

    // ======================================================================================== //
    //   Tests
    TestCase {
        name: "UsbDac"
        when: windowShown

        function init() {
            Tr.force("")
            page.streamingInfo = ""
            page.updates = 0
        }

        // Without llusbdac
        function test_1_without_llusbdac() {
            put("meter", "")
            wait(900)
            compare(pm.available, false)
            compare(findChild(pm, "patchmanUsbDacDirect").visible, false)
            compare(page.updates, 0)
            compare(page.streamingInfo, "")
        }

        // Direct, playing
        function test_2_direct_playing() {
            put("meter", "0 3 96000 24 " + peak(-30) + " " + peak(-10) + " 0\n")
            tryCompare(page, "streamingInfo", "PCM 96 kHz", 2000)
            verify(pm.available)
            verify(findChild(pm, "patchmanUsbDacDirect").visible)
            compare(findChild(pm, "patchmanUsbDacDirect").checked, true)
            tryVerify(function() { return page.lastLevel !== null && page.lastLevel[0] === 31 - T.segments(-30) }, 2000)
            compare(page.lastLevel[1], 31 - T.segments(-10))
            // Hold marks sit on the levels
            compare(page.lastHold[0], 31 - T.segments(-30))
            put("meter", "0 3 44100 16 " + peak(-30) + " " + peak(-10) + " 0\n")
            tryCompare(page, "streamingInfo", "PCM 44.1 kHz", 2000)
            put("meter", "0 3 352800 32 " + peak(-30) + " " + peak(-10) + " 0\n")
            tryCompare(page, "streamingInfo", "PCM 352.8 kHz", 2000)
        }

        // Meter scale
        function test_3_scale() {
            compare(T.segments(-100), 0)
            compare(T.segments(-60), 0)
            compare(T.segments(-40), 5)
            compare(T.segments(-30), 10)
            compare(T.segments(-20), 15)
            compare(T.segments(-10), 20)
            compare(T.segments(-5), 25)
            compare(T.segments(-0.01), 30)
            compare(T.segments(0), 31)
            compare(Math.round(T.dbfs(peak(-20))), -20)
            compare(T.format(48000), "PCM 48 kHz")
            compare(T.format(176400), "PCM 176.4 kHz")
        }

        // Idle falls back
        function test_4_idle_falls_back() {
            put("meter", "0 3 48000 24 " + peak(-6) + " " + peak(-6) + " 0\n")
            tryCompare(page, "streamingInfo", "PCM 48 kHz", 2000)
            // Host stops: no format, meter falls (20 dB/s, then the hold)
            put("meter", "0 1 48000 24 0 0 0\n")
            tryCompare(page, "streamingInfo", "", 2000)
            tryVerify(function() { return page.lastLevel[0] === 31 && page.lastHold[0] === 32 }, 6000)
        }

        // Sony's route untouched
        function test_5_sony_route_untouched() {
            put("meter", "0 3 48000 24 " + peak(-6) + " " + peak(-6) + " 0\n")
            tryCompare(page, "streamingInfo", "PCM 48 kHz", 2000)
            // Sony's route: one blank, then Sony's service owns line and meter
            put("meter", "1 0 0 0 0 0 1\n")
            tryVerify(function() { return page.lastLevel[0] === 32 }, 2000)
            page.streamingInfo = "PCM 96 kHz"      // as Sony's service would
            var n = page.updates
            wait(500)
            compare(page.streamingInfo, "PCM 96 kHz")
            compare(page.updates, n)
            compare(findChild(pm, "patchmanUsbDacDirect").checked, false)
        }

        // Switch writes the route and a note
        function test_6_switch_writes_route_and_note() {
            put("meter", "0 1 48000 24 0 0 0\n")
            tryCompare(pm, "ours", true, 2000)
            var sw = findChild(pm, "patchmanUsbDacDirect")
            compare(sw.checked, true)
            sw.clicked()
            compare(sw.checked, false)
            compare(page.streamingInfo, T.SONY)
            wait(300)
            fetch("route"); fetch("usb-dac.txt")
            tryVerify(function() { return files["route"] === "sony\n" && files["usb-dac.txt"] === "sony\n" }, 2000)
            // Note stays 4 s, then the format again (idle: empty)
            wait(1000)
            compare(page.streamingInfo, T.SONY)
            tryCompare(page, "streamingInfo", "", 5000)
            put("meter", "0 1 48000 24 0 0 1\n")
            wait(300)
            sw.clicked()
            compare(page.streamingInfo, T.DIRECT)
            wait(300)
            fetch("route")
            tryVerify(function() { return files["route"] === "direct\n" }, 2000)
        }

        // Sound settings Direct lock
        function test_8_sound_settings_direct_lock() {
            put("state", "0\n")
            put("usb-dac-srcdirect.txt", "")
            panel.is_direct_sound = false
            panel.is_enable_direct_sound = true
            tryCompare(lock, "on", false, 3000)
            compare(directSound.checked, false)
            compare(directSound.enabled, true)
            compare(innerSwitch.checked, false)
            // USB DAC mode on llusbdac: switch locked on
            put("state", "3\n")
            tryCompare(lock, "on", true, 4000)
            tryCompare(panel, "is_direct_sound", true, 3000)
            compare(directSound.checked, true)
            compare(directSound.enabled, false)
            compare(innerSwitch.checked, true)
            wait(300)
            fetch("usb-dac-srcdirect.txt")
            tryVerify(function() { return files["usb-dac-srcdirect.txt"] === "0\n" }, 2000)
            // Sony re-sets the switch meanwhile: still on
            directSound.checked = false
            compare(directSound.checked, true)
            // Direct off or USB DAC mode left: user's setting back, file emptied
            put("state", "0\n")
            tryCompare(lock, "on", false, 4000)
            tryCompare(panel, "is_direct_sound", false, 3000)
            compare(directSound.checked, false)
            compare(directSound.enabled, true)
            compare(innerSwitch.checked, false)
            wait(300)
            fetch("usb-dac-srcdirect.txt")
            tryVerify(function() { return files["usb-dac-srcdirect.txt"] === "" }, 2000)
            panel.is_enable_direct_sound = false
            compare(directSound.enabled, false)
            panel.is_enable_direct_sound = true
            // User with Direct Source on keeps it, Sony not asked
            panel.is_direct_sound = true
            var n = panel.asked
            put("state", "2\n")
            tryCompare(lock, "on", true, 4000)
            wait(2500)
            compare(panel.asked, n)
            put("state", "0\n")
            tryCompare(lock, "on", false, 4000)
            wait(500)
            compare(panel.is_direct_sound, true)
            compare(panel.asked, n)
            // llusbdac not loaded: nothing changes
            put("state", "")
            wait(2500)
            compare(lock.on, false)
            compare(directSound.checked, true)
        }

        // Dark screen: the meter is not read until the backlight is back
        function test_8a_no_reads_in_the_dark() {
            verify(pm.screenLit)
            var poll = null, lit = null
            for (var i = 0; i < pm.data.length; i++) {
                if (pm.data[i].objectName === "patchmanUsbDacPoll") poll = pm.data[i]
                if (pm.data[i].objectName === "patchmanUsbDacLit") lit = pm.data[i]
            }
            verify(poll && lit)
            verify(poll.running && lit.running)
            put("brightness", "0\n")
            tryCompare(pm, "screenLit", false, 4000)
            verify(!poll.running && lit.running)
            compare(lit.interval, 1000)
            put("brightness", "25\n")
            tryCompare(pm, "screenLit", true, 2000)
            verify(poll.running)
            // Page gone: neither reads
            page.visible = false
            verify(!poll.running && !lit.running)
            page.visible = true
        }

        // Second page's lock reads only while it shows
        function test_8b_one_lock_watches_hidden() {
            var c = Qt.createComponent(Qt.resolvedUrl("usbdac/UsbDacDirect.qml"))
            var other = c.createObject(root, { url: root.dir + "state", saveUrl: root.dir + "usb-dac-srcdirect.txt" })
            other.attach(panel, directSound)
            verify(lock.keeps && !other.keeps)
            // First one gone: the next takes over
            S.release(lock)
            verify(other.keeps)
            S.release(other)
            S.attach(lock)
            verify(lock.keeps)
            other.destroy()
        }

        // Settings Direct Source row
        function test_9_settings_direct_source_row() {
            put("state", "0\n")
            settings.isSourceDirectOn = false
            tryVerify(function() { return pmLl.item && pmLl.item.on === false }, 3000)
            compare(directRow.checked, false)
            compare(directRow.enabled, true)
            compare(directRow.checkboxHideWhenDisabled, true)
            put("state", "2\n")
            tryCompare(settings, "pmLlOn", true, 3000)
            compare(directRow.checked, true)
            compare(directRow.enabled, false)
            compare(directRow.checkboxHideWhenDisabled, false)
            put("state", "0\n")
            tryCompare(settings, "pmLlOn", false, 3000)
            compare(directRow.checked, false)
            compare(directRow.enabled, true)
            settings.isSourceDirectOn = true
            compare(directRow.checked, true)
        }

        // While llusbdac plays the meter is ours
        function test_11_meter_is_ours() {
            put("meter", "0 3 48000 24 " + peak(-6) + " " + peak(-6) + " 0\n")
            tryCompare(page, "pmMeter", true, 2000)
            tryVerify(function() { return page.lastLevel !== null && page.lastLevel[0] === 31 - T.segments(-6) }, 2000)
            page.frameUpdate([32, 32], [32, 32])            // Sony's idle service: not drawn
            compare(page.lastLevel[0], 31 - T.segments(-6))
            // Two short reads: still ours; the third: llusbdac gone, Sony's again
            pm.misses = 0
            pm.apply("x")
            pm.apply("")
            verify(pm.available)
            compare(page.pmMeter, true)
            pm.apply("x")
            verify(!pm.available)
            compare(page.pmMeter, false)
            compare(page.lastLevel[0], 32, "left blank for Sony")
            // Sony's route: Sony's updates drawn
            put("meter", "1 0 0 0 0 0 1\n")
            tryVerify(function() { return pm.available && !pm.ours }, 2000)
            compare(page.pmMeter, false)
            page.frameUpdate([5, 5], [32, 32])
            compare(page.lastLevel[0], 5)
        }

        // Languages
        function test_7_languages() {
            Tr.force("ja")
            verify(T.sony() !== T.SONY)
            verify(T.mode() !== T.MODE)
            verify(T.modeRow(true) !== T.MODE_ROW)
            verify(T.modeRow(false) !== T.MODE_OFF)
            Tr.force("zh_TW")
            verify(T.direct() !== T.DIRECT)
            verify(T.mode() !== T.MODE)
            verify(T.modeRow(true) !== T.MODE_ROW)
            verify(T.modeRow(false) !== T.MODE_OFF)
            Tr.force("")
            compare(T.sony(), T.SONY)
            compare(T.mode(), T.MODE)
        }

        // Settings' Direct Mode row follows llusbdac's route
        function test_10_settings_direct_mode() {
            // llusbdac not loaded: greyed, tap does nothing
            put("mode-route", "")
            put("mode-save.txt", "")
            tryCompare(modeRow, "available", false, 3000)
            compare(modeRow.enabled, false)
            compare(modeRow.checked, false)
            compare(modeRow.title, T.MODE)
            compare(modeRow.description, T.MODE_OFF)
            modeRow.clicked()
            wait(300)
            fetch("mode-save.txt")
            tryVerify(function() { return files["mode-save.txt"] === "" }, 2000)
            // Direct: on, with the description
            put("mode-route", "0\n")
            tryCompare(modeRow, "available", true, 3000)
            compare(modeRow.enabled, true)
            compare(modeRow.checked, true)
            compare(modeRow.description, T.MODE_ROW)
            // Tap: Sony's route, written and saved
            modeRow.visible = false
            modeRow.clicked()
            compare(modeRow.checked, false)
            wait(300)
            fetch("mode-route"); fetch("mode-save.txt")
            tryVerify(function() { return files["mode-route"] === "sony\n" && files["mode-save.txt"] === "sony\n" }, 2000)
            put("mode-route", "1\n")
            modeRow.visible = true
            wait(1500)
            compare(modeRow.checked, false)
            compare(modeRow.available, true)
            // USB DAC screen's switch changes it: row follows
            put("mode-route", "0\n")
            tryCompare(modeRow, "checked", true, 3000)
            // Tap back to Direct
            modeRow.visible = false
            modeRow.clicked()
            compare(modeRow.checked, false)
            modeRow.clicked()
            compare(modeRow.checked, true)
            wait(300)
            fetch("mode-route"); fetch("mode-save.txt")
            tryVerify(function() { return files["mode-route"] === "direct\n" && files["mode-save.txt"] === "direct\n" }, 2000)
            put("mode-route", "0\n")
            modeRow.visible = true
            wait(1500)
            compare(modeRow.checked, true)
            // Text lines fit Sony's row (no wrap, max 4 description lines)
            compare(T.MODE_ROW.split("\n").length, 4)
        }
    }
}
