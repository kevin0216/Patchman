import QtQuick 2.4
import QtTest 1.0
import "framework"

// Host test for the DSEE logo in Sony's status bar (r41): Sony's status bar (resource 0x5fefd6 with the
// v1.5.1 and ZX300 patches, written by prepare-dsee-badge.py) loads ui/topbar/DseeBadge.qml, which shows
// DSEE HX or DSEE Ultimate from libpm_dsee.so's state file: unscaled on whole pixels, on row 1 after the
// BALANCED badge or the BLUETOOTH / USB AUDIO label (DSEE Ultimate on two lines), or in the badge's place
// (DSEE Ultimate on one line) with the format text moved to row 2, centred on the badge's pill and clear
// of row 2. It follows the file (read once a second, and at once on a track change), holds the logo only
// while paused on the same track, hides it while Sony's Source Direct icon is on, and reads nothing
// while nothing is loaded or the bar is hidden; the screen's state does not matter. Run from the
// fixture, with QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1 (Qt 5.15).
Item {
    id: root
    width: 480
    height: 120
    readonly property string dir: Qt.resolvedUrl("state/")
    readonly property string play: "stat_notify_audio_track_play.png"
    readonly property string pause: "stat_notify_audio_track_pause.png"
    property var viewstyle: ({
        textsize: {LL: 36, L: 26, M: 24, S: 22, SS: 20, SSS: 18},
        textcolor: {L1: "#ffffff", L2: "#989898", L3: "#666666", D1: "#212121", Y1: "#c0a565"},
        bgcolor: {L1: "#ffffff", D1: "#000000"},
        empty_string: "", font_family: ""})

    function put(name, text) { var x = new XMLHttpRequest(); x.open("PUT", dir + name); x.send(text) }

    Component { id: barComponent; VolumeArea {} }

    TestCase {
        id: test
        name: "DseeBadge"
        when: windowShown

        property var bar: null
        // Sony's status bar for an output, the state file in the fixture saying `state`; `format` is
        // set after the logo knows its file, so no read ever goes to the host's /tmp.
        function make(outputType, balanced, format, state) {
            put("pm-dsee-active", state || "")
            bar = barComponent.createObject(root, { useVolumeArea: true, visibleVolumeArea: true, volumeDisplayType: "Numeric",
                                                    volume: 40, maxVolume: 120, outputType: outputType, visibleBalanceIcon: balanced,
                                                    soundQualityText: "" })
            verify(bar !== null)
            tryVerify(function () { return bar.item !== null }, 2000, "the status bar loads")
            var b = null
            tryVerify(function () { b = findChild(bar.item, "patchmanDseeBadge"); return b !== null }, 2000, "the logo loads")
            tryVerify(function () { return b.cluster !== null }, 2000, "the logo has the cluster")
            b.url = dir + "pm-dsee-active"
            b.funcUrl = dir + "func-state"
            bar.soundQualityText = format
            return b
        }
        function cleanup() { if (bar) bar.destroy(); bar = null; put("pm-dsee-active", ""); put("func-state", "") }
        function cluster() { return findChild(bar.item, "compactStatusCluster") }
        function glyph() { return findChild(cluster(), "compactPlaybackGlyph") }
        // Sony's format text (an SCmnLabel showing qualityText)
        function formatLabel() {
            var found = null
            function walk(item) {
                for (var i = 0; i < item.children.length && !found; i++) {
                    var c = item.children[i]
                    if (c.text !== undefined && c.elide === Text.ElideRight) found = c
                    else walk(c)
                }
            }
            walk(bar.item)
            return found
        }
        // the logo's top left in the status bar
        function at(b) { return b.mapToItem(bar.item, 0, 0) }
        // the pill of Sony's badge or label `item` as the status bar draws it (y 11-35 of the 46 px
        // image, at 75%), in the status bar
        function pill(item) {
            return { top: item.mapToItem(bar.item, 0, 11).y, bottom: item.mapToItem(bar.item, 0, 35).y,
                     centre: item.mapToItem(bar.item, 0, 23).y }
        }
        // the logo's vertical centre within 0.5 px of the pill's
        function centredOn(b, item, what) {
            var p = pill(item)
            compare(p.top, 11.25, what + ": the pill's top")
            compare(p.bottom, 29.25, what + ": the pill's bottom")
            var c = at(b).y + b.height / 2
            verify(Math.abs(c - p.centre) <= 0.5, what + ": logo centre " + c + ", pill centre " + p.centre)
        }
        // the top of the format text's ink (row 2), in the status bar
        function textTop() {
            var t = formatLabel()
            var fm = Qt.createQmlObject('import QtQuick 2.4; FontMetrics {}', root)
            fm.font = t.font
            var r = fm.tightBoundingRect(t.text)
            fm.destroy()
            return t.mapToItem(bar.item, 0, t.baselineOffset).y + r.y
        }
        // at least 2 px between the logo's bottom and the format text, and the logo left of the cluster
        function clearOfRow2(b, what) {
            var gap = textTop() - (at(b).y + b.height)
            verify(gap >= 2, what + ": " + gap + " px above the format text")
            verify(at(b).x + b.width < cluster().mapToItem(bar.item, 0, 0).x, what + ": left of the cluster")
            var t = formatLabel()
            verify(t.mapToItem(bar.item, t.width, 0).x <= cluster().mapToItem(bar.item, 0, 0).x, what + ": the format text left of the cluster")
        }
        // Sony's Source Direct status icon in the cluster's icon model
        function sourceDirect(on) {
            var m = cluster().statusModel
            if (on) m.append({ QmlIntRole: 1, ParamAnimationImageRole: "stat_sys_source_direct_on.png", ParamIntFrameSize: 28 })
            else m.clear()
        }

        function test_01_hidden_with_no_state_or_nothing_loaded() {
            var b = make("HeadPhone", true, "FLAC 44.1kHz/16bit")
            verify(b.polling)
            wait(1500)
            verify(!b.visible, "no state: hidden")
            compare(b.engine, "")
            // nothing loaded: hidden, and no reads
            put("pm-dsee-active", "hx\n")
            bar.soundQualityText = ""
            verify(!b.polling)
            verify(!b.visible)
            var reads = b.serial
            wait(2500)
            compare(b.serial, reads, "no reads while nothing is loaded")
            verify(!b.visible)
            // a missing file reads as no state
            b.url = dir + "no-such-file"
            bar.soundQualityText = "FLAC 44.1kHz/16bit"
            wait(1500)
            verify(!b.visible, "no file: hidden")
            verify(b.serial > reads, "reads while something is loaded")
        }

        // The PNGs are the logos' on-screen size, drawn unscaled: DSEE's capitals 10 px (the BALANCED
        // lettering at 75%); DSEE Ultimate beside a badge with "Ultimate" 7 px under them after a 2 px
        // gap, in the badge's place on one line.
        function test_02_sizes_and_variants() {
            var b = make("HeadPhone", true, "MP3 320kbps", "hx\n")
            tryCompare(b, "visible", true, 1500)
            compare(b.engine, "hx")
            verify(String(b.source).match(/topbar\/dsee-hx\.png$/))
            compare(b.status, Image.Ready)
            compare(b.scale, 1)
            compare(b.sourceSize.width, 77)
            compare(b.sourceSize.height, 10)
            compare(b.width, 77)
            compare(b.height, 10)
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            verify(b.visible)
            verify(String(b.source).match(/topbar\/dsee-ultimate\.png$/), "two lines beside BALANCED")
            compare(b.status, Image.Ready)
            compare(b.scale, 1)
            compare(b.sourceSize.width, 47)
            compare(b.sourceSize.height, 10 + 2 + 7)
            compare(b.width, 47)
            compare(b.height, 19)
            bar.visibleBalanceIcon = false
            verify(String(b.source).match(/topbar\/dsee-ultimate-wide\.png$/), "one line in the badge's place")
            tryCompare(b, "status", Image.Ready, 1000)
            compare(b.scale, 1)
            compare(b.sourceSize.width, 118)
            compare(b.sourceSize.height, 10)
            compare(b.width, 118)
            compare(b.height, 10)
            // about one read a second while something plays
            var reads = b.serial
            wait(2600)
            verify(b.serial - reads >= 2 && b.serial - reads <= 4, "reads: " + (b.serial - reads))
        }

        // The badge at its transform (x 3, y -7, 75%, top left): its pill (x 12-102, y 11-35 of the 114x46
        // image) at y 11.25-29.25, centre 20.25. The logo 8 px (6 at 75%) after the pill, on whole
        // pixels, centred on it as a whole: DSEE HX (10 px) at y 15, DSEE Ultimate (19 px) at y 11.
        function test_03_next_to_balanced() {
            var b = make("HeadPhone", true, "FLAC 96kHz/24bit", "hx\n")
            tryCompare(b, "visible", true, 1500)
            verify(b.balance.visible)
            compare(b.balance.scale, 0.75)
            compare(b.scale, 1)
            compare(b.x, 86)
            compare(b.y, 5)
            verify(b.x > 3 + 102 * 0.75 + 5, "after the pill")
            var p = at(b)
            compare(p.x, Math.round(p.x), "whole pixels")
            compare(p.y, Math.round(p.y), "whole pixels")
            compare(p.y, 15)
            centredOn(b, b.balance, "BALANCED, DSEE HX")
            clearOfRow2(b, "BALANCED, DSEE HX")
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            verify(String(b.source).match(/dsee-ultimate\.png$/))
            compare(b.x, 86)
            compare(b.y, 1)
            compare(at(b).y, 11)
            centredOn(b, b.balance, "BALANCED, DSEE Ultimate")
            clearOfRow2(b, "BALANCED, DSEE Ultimate")
            // the format text stays on row 2, at the left
            var t = formatLabel()
            compare(t.text, "FLAC 96kHz/24bit")
            compare(t.anchors.verticalCenterOffset, 8)
            compare(t.anchors.leftMargin, 12)
        }

        function test_04_next_to_bluetooth_and_usb_audio() {
            var b = make("Bluetooth", false, "AAC 256kbps", "hx\n")
            tryCompare(b, "visible", true, 1500)
            verify(b.label.visible)
            verify(!b.balance.visible)
            compare(b.scale, 1)
            compare(b.x, 83)        // 3 + (99 + 8) * 0.75 = 83.25
            compare(b.y, 5)
            centredOn(b, b.label, "Bluetooth, DSEE HX")
            clearOfRow2(b, "Bluetooth, DSEE HX")
            compare(formatLabel().anchors.verticalCenterOffset, 8)
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            verify(String(b.source).match(/dsee-ultimate\.png$/), "two lines beside Bluetooth")
            compare(b.y, 1)
            centredOn(b, b.label, "Bluetooth, DSEE Ultimate")
            clearOfRow2(b, "Bluetooth, DSEE Ultimate")
            // another output: the file is read at once, no wait
            bar.outputType = "USB Audio"
            verify(b.label.visible)
            tryCompare(b, "visible", true, 300)
            verify(String(b.source).match(/dsee-ultimate\.png$/), "two lines beside USB AUDIO")
            compare(b.x, 86)        // 3 + (103 + 8) * 0.75 = 86.25
            compare(b.y, 1)
            centredOn(b, b.label, "USB AUDIO, DSEE Ultimate")
            clearOfRow2(b, "USB AUDIO, DSEE Ultimate")
            put("pm-dsee-active", "hx\n")
            tryCompare(b, "engine", "hx", 1500)
            compare(b.y, 5)
            centredOn(b, b.label, "USB AUDIO, DSEE HX")
        }

        // No badge (3.5 mm, line out): in its place at x 12, centred on where its pill would be (the
        // invisible badge keeps the place and the 75% while there is format text); DSEE Ultimate on one
        // line (118 px), clear of the format text on row 2 and of the cluster, with the widest formats.
        function test_05_in_the_badge_place() {
            var b = make("HeadPhone", false, "FLAC 44.1kHz/16bit", "hx\n")
            var t = formatLabel()
            compare(t.anchors.verticalCenterOffset, 0, "no badge, no logo yet: the text in the middle")
            tryCompare(b, "visible", true, 1500)
            verify(!b.balance.visible && !b.label.visible)
            compare(b.scale, 1)
            compare(b.x, 12)        // 3 + 12 * 0.75
            compare(b.y, 5)
            centredOn(b, b.balance, "3.5 mm, DSEE HX")
            compare(t.anchors.verticalCenterOffset, 8, "the format text on row 2")
            compare(t.anchors.leftMargin, 12)
            clearOfRow2(b, "3.5 mm, DSEE HX")
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            verify(String(b.source).match(/dsee-ultimate-wide\.png$/), "3.5 mm: one line")
            compare(b.x, 12)
            compare(b.y, 5)
            compare(b.width, 118)
            centredOn(b, b.balance, "3.5 mm, DSEE Ultimate")
            var formats = ["FLAC 24bit/192kHz", "FLAC 384kHz/32bit", "DSD 11.2MHz/1bit", "MQA 352.8kHz/24bit"]
            for (var i = 0; i < formats.length; i++) {
                bar.soundQualityText = formats[i]
                tryCompare(b, "visible", true, 1500)
                clearOfRow2(b, "3.5 mm, DSEE Ultimate, " + formats[i])
            }
            // line out: Sony keeps the badge's slot left of the text; with the logo it is on row 2
            bar.outputType = "LineOut"
            tryCompare(b, "visible", true, 1500)
            verify(String(b.source).match(/dsee-ultimate-wide\.png$/), "line out: one line")
            compare(b.x, 12)
            centredOn(b, b.balance, "line out, DSEE Ultimate")
            compare(t.anchors.leftMargin, 12)
            compare(t.anchors.verticalCenterOffset, 8)
            clearOfRow2(b, "line out, DSEE Ultimate")
            // the network player's format, the longest it makes
            bar.soundQualityText = ""
            cluster().netFormat = "OPUS 160kbps 48kHz"
            tryCompare(b, "visible", true, 1500)
            clearOfRow2(b, "line out, DSEE Ultimate, network player")
            cluster().netFormat = ""
        }

        // The file is followed: a change shows at the next read (a second at most); a track change is
        // read at once (no wait: the shim publishes per track).
        function test_06_follows_the_file() {
            var b = make("HeadPhone", true, "MP3 320kbps", "hx\n")
            tryCompare(b, "visible", true, 1500)
            put("pm-dsee-active", "")
            tryCompare(b, "visible", false, 1300, "playing, the file empty: hidden at the next read")
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1300)
            // a track DSEE does not take: the shim empties the file at once; read at once
            put("pm-dsee-active", "")
            wait(100)                   // (the PUT is done)
            var reads = b.serial
            bar.soundQualityText = "FLAC 96kHz/24bit"
            verify(b.serial > reads, "read at the track change")
            tryCompare(b, "visible", false, 300, "hidden at once")
            // the next track DSEE takes: shown at once
            put("pm-dsee-active", "hx\n")
            wait(100)
            bar.soundQualityText = "AAC 256kbps"
            tryCompare(b, "visible", true, 300, "shown at once")
            compare(b.engine, "hx")
            // nothing loaded: hidden at once
            bar.soundQualityText = ""
            verify(!b.visible)
        }

        // r42 (owner: the logo stayed after DSEE Ultimate was turned off, the file empty): a read asked
        // for while one runs follows it. Qt's XMLHttpRequest clears a request's QML context after its last
        // callback, so a request sent again from inside that callback never calls back: the reader stayed
        // busy and the logo froze. The follow-up starts from the event loop instead.
        function test_06b_follow_up_read_is_not_lost() {
            var b = make("HeadPhone", false, "AAC 256kbps", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            for (var i = 0; i < 5; i++) {
                b.read()
                b.read()                                // (asked for while the first runs: follows it)
                tryCompare(b, "readerBusy", false, 1000, "the follow-up read finished")
            }
            put("pm-dsee-active", "")
            tryCompare(b, "visible", false, 1500, "DSEE off, the file empty: hidden at the next read")
            put("pm-dsee-active", "hx\n")
            tryCompare(b, "engine", "hx", 1500, "and it follows the file again")
        }

        // Paused, the shim's file empties; the logo stays for the same track, so the format text keeps
        // its row. Resumed, the empty file left from the pause does not hide it (the shim names the
        // engine within 0.1 s of the next frame).
        function test_07_held_only_while_paused() {
            var b = make("HeadPhone", false, "MP3 320kbps", "hx\n")
            var t = formatLabel()
            tryCompare(b, "visible", true, 1500)
            glyph().nativeName = root.pause
            verify(b.paused)
            put("pm-dsee-active", "")
            var reads = b.serial
            for (var i = 0; i < 8; i++) {
                wait(500)
                verify(b.visible, "held while paused")
                compare(t.anchors.verticalCenterOffset, 8, "the format text keeps row 2")
            }
            verify(b.serial - reads >= 3, "the file was read (empty) meanwhile")
            compare(b.engine, "hx")
            // resumed: held until the file names the engine (here 0.6 s later)
            glyph().nativeName = root.play
            verify(!b.paused)
            for (i = 0; i < 3; i++) { wait(200); verify(b.visible, "resumed, before DSEE's next frame") }
            put("pm-dsee-active", "hx\n")
            for (i = 0; i < 8; i++) {
                wait(250)
                verify(b.visible)
                compare(t.anchors.verticalCenterOffset, 8)
            }
            verify(!b.bridge, "following the file again")
            // DSEE switched off while paused: on resuming, the logo goes when the 2 s are over
            glyph().nativeName = root.pause
            put("pm-dsee-active", "")
            wait(1200)
            verify(b.visible)
            glyph().nativeName = root.play
            wait(1500)
            verify(b.visible, "still within the 2 s")
            tryCompare(b, "visible", false, 1500, "no DSEE after resuming: hidden")
            // another track while paused: no hold for it
            put("pm-dsee-active", "hx\n")
            tryCompare(b, "visible", true, 1500)
            glyph().nativeName = root.pause
            put("pm-dsee-active", "")
            wait(1200)
            verify(b.visible)
            bar.soundQualityText = "AAC 256kbps"
            tryCompare(b, "visible", false, 300, "another track: the hold is gone")
        }

        // Sony's Source Direct icon: hidden at once, playing or paused; off again: the file is followed.
        function test_08_source_direct() {
            var b = make("HeadPhone", true, "MP3 320kbps", "ultimate\n")
            tryCompare(b, "visible", true, 1500)
            sourceDirect(true)
            tryCompare(b, "sourceDirect", true, 200)
            verify(!b.visible, "Source Direct on: hidden at once")
            sourceDirect(false)
            tryCompare(b, "visible", true, 400, "Source Direct off: the file again, read at once")
            glyph().nativeName = root.pause
            put("pm-dsee-active", "")
            wait(1200)
            verify(b.visible, "held while paused")
            sourceDirect(true)
            tryCompare(b, "visible", false, 200, "Source Direct on while paused: hidden at once")
            sourceDirect(false)
            wait(500)
            verify(!b.visible, "the hold is gone")
            glyph().nativeName = root.play
        }

        // The screen's state does not stop the reads (nothing in reach tells it promptly): the logo is
        // current when the screen comes on.
        function test_09_screen_off_and_on() {
            var b = make("HeadPhone", true, "FLAC 44.1kHz/16bit", "hx\n")
            tryCompare(b, "visible", true, 1500)
            var power = cluster().batteryModel
            power.screenOn = false
            verify(b.polling)
            var reads = b.serial
            put("pm-dsee-active", "ultimate\n")
            wait(2200)
            verify(b.serial - reads >= 2, "reads go on with the screen off")
            compare(b.engine, "ultimate", "current when the screen comes on")
            power.screenOn = true
            compare(b.engine, "ultimate")
        }

        function test_10_network_player_format() {
            var b = make("HeadPhone", true, "")
            wait(1200)
            verify(!b.visible)
            compare(b.serial, 0, "no reads with no format")
            put("pm-dsee-active", "ultimate\n")
            wait(100)
            cluster().netFormat = "OPUS 160kbps"
            tryCompare(b, "visible", true, 300)
            compare(b.engine, "ultimate")
            cluster().netFormat = ""
            verify(!b.visible)
            compare(b.engine, "", "nothing loaded")
        }

        function test_11_hidden_status_bar_does_not_read() {
            var b = make("HeadPhone", true, "FLAC 44.1kHz/16bit", "hx\n")
            tryCompare(b, "visible", true, 1500)
            bar.visibleVolumeArea = false
            verify(!b.polling)
            var reads = b.serial
            wait(2200)
            compare(b.serial, reads, "no reads while the status bar is hidden")
            bar.visibleVolumeArea = true
            verify(b.visible, "the logo kept")
            tryCompare(b, "serial", reads + 1, 300, "a read at once")
        }

        // r41: USB DAC and the Bluetooth receiver show no format text; the hook's function mode lets
        // the logo follow the file there, in the badge's place.
        function test_12_usb_dac_and_bluetooth_receiver() {
            put("func-state", "keys sony suspended 0 sony 0 sleep sony func 1\n")
            var b = make("HeadPhone", false, "", "hx\n")
            tryCompare(b, "funcMode", 1, 3000)
            tryCompare(b, "visible", true, 2500)
            compare(b.engine, "hx")
            compare(b.x, 12)
            put("pm-dsee-active", "ultimate\n")
            tryCompare(b, "engine", "ultimate", 1500)
            verify(String(b.source).match(/dsee-ultimate-wide\.png$/), "one line in the badge's place")
            put("func-state", "keys sony suspended 0 sony 0 sleep sony func 7\n")
            tryCompare(b, "funcMode", 7, 3000)
            verify(b.visible)
            sourceDirect(true)
            tryCompare(b, "visible", false, 1500)
            sourceDirect(false)
            tryCompare(b, "visible", true, 1500)
            put("func-state", "keys sony suspended 0 sony 0 sleep sony func 0\n")
            tryCompare(b, "funcMode", 0, 3000)
            verify(!b.visible, "music playback with no format text: nothing playing")
        }
    }
}
