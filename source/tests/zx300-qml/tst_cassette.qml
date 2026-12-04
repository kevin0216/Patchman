import QtQuick 2.3
import QtTest 1.0
import "cassette"
import "cassette/Tapes.js" as Tapes
import "i18n/Tr.js" as Tr

// Host test for the ZX300 cassette screen (r45, ui/cassette): Wampy's tape for each format (Tapes.js),
// the choices kept in cassette-skins.txt (CassettePreferences.qml), the cassette showing Sony's song or
// the network player's (Cassette.qml, NetState reading state.json), and Settings > Cassette Screen as
// a page (CassetteRow.qml, CassettePanel.qml). Run from the fixture prepare-cassette.py writes, with
// QML_XHR_ALLOW_FILE_READ/WRITE=1 (Qt 5.15).
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ LL: 36, L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464", Y1: "#ffd200", R1: "#ff6464" })
        property var bgcolor: ({ D1: "#000000" })
    }
    // the main window's v1.5.1 property, which the cassette and its page reach
    property var cassetteSettings: null

    readonly property string defaults: "mp3_128 chf chf\nmp3_160 bhf other\nmp3_256 ahf other\nmp3_320 jhf other\n"
        + "flac ucx other\naiff ucx_s other\npcm duad other\nhires metal other\ndsd metal_master metal_master\n"

    function put(name, text) {
        var x = new XMLHttpRequest()
        x.open("PUT", dir + name, false)
        x.send(text)
    }
    function get(name) {
        var x = new XMLHttpRequest()
        x.open("GET", dir + name + "?r=" + Date.now(), false)
        x.send()
        return x.responseText || ""
    }
    function find(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (var i = 0; i < item.children.length; i++) {
            var r = find(item.children[i], name)
            if (r) return r
        }
        if (item.contentItem && item.contentItem !== item) return find(item.contentItem, name)
        return null
    }
    function prefsWith(enabled, skins) {
        put("cassette-enabled.txt", enabled + "\n")
        put("cassette-skins.txt", skins)
        var c = Qt.createComponent("cassette/CassettePreferences.qml")
        var p = c.createObject(root)
        tc.tryCompare(p, "ready", true, 3000)
        tc.tryVerify(function () { return p.skinsVersion > 0 }, 3000)
        return p
    }

    // Sony's player window and its player screen, as the cassette reads them
    QtObject {
        id: controls
        property bool playState: false
        property string playTitle: ""
    }
    QtObject {
        id: sonyWindow
        property var basicPlayerControls: controls
        property var headerArea: null
    }
    QtObject {
        id: sonyScreen
        property var meta_data: ({})
    }
    QtObject {
        id: sonyHeader
        property string soundQualityText: ""
    }

    TestCase {
        id: tc
        name: "ZX300Cassette"
        when: windowShown

        function relang(code, marker) {
            Tr.force(code)
            root.viewstyle.empty_string = marker
            wait(40)
        }
        function cleanup() {
            Tr.force("")
            root.viewstyle.empty_string = ""
            if (root.cassetteSettings) { root.cassetteSettings.destroy(); root.cassetteSettings = null }
            put("net/state.json", "{}")
            sonyWindow.headerArea = null
            sonyHeader.soundQualityText = ""
        }

        // 1. Wampy's formats, from Sony's text and the network player's
        function test_1_formats() {
            var cases = [
                ["MP3 128kbps", "mp3_128"], ["AAC 96kbps", "mp3_128"], ["HE-AAC 48kbps", "mp3_128"], ["AAC 128 kbps", "mp3_128"],
                ["MP3 160kbps", "mp3_160"], ["Ogg Vorbis 160 kbps", "mp3_160"], ["MP3 192kbps", "mp3_256"], ["AAC 256 kbps", "mp3_256"],
                ["MP3 320kbps", "mp3_320"], ["AAC", "mp3_320"], ["Opus", "mp3_320"],
                ["FLAC 44.1kHz/16bit", "flac"], ["ALAC 44.1kHz/16bit", "flac"], ["APE 44.1kHz/16bit", "flac"], ["FLAC 96kHz/16bit", "flac"],
                ["FLAC 96kHz/24bit", "hires"], ["FLAC 48 kHz / 24 bit", "hires"], ["FLAC 384kHz/32bit", "hires"], ["FLAC 96 kHz /\n24 bit", "hires"],
                ["WAV 44.1 kHz / 16 bit", "pcm"], ["WAV 192kHz/24bit", "hires"], ["AIFF 44.1kHz/16bit", "aiff"], ["AIFF 96kHz/24bit", "hires"],
                ["DSD 2.8MHz/1bit", "dsd"], ["DSD 11.2MHz/1bit", "dsd"], ["", ""], ["   ", ""], [undefined, ""]
            ]
            for (var i = 0; i < cases.length; i++) compare(Tapes.classify(cases[i][0]), cases[i][1], String(cases[i][0]))
            // every format has a tape and reels that exist
            for (var f = 0; f < Tapes.FORMATS.length; f++) {
                verify(Tapes.find(Tapes.TAPES, Tapes.FORMATS[f].tape), Tapes.FORMATS[f].key)
                verify(Tapes.find(Tapes.REELS, Tapes.FORMATS[f].reel), Tapes.FORMATS[f].key)
            }
        }

        // 2. cassette-skins.txt: Wampy's choices as install.sh writes them; a bad line keeps Wampy's
        function test_2_skins_file() {
            compare(Tapes.write(Tapes.defaults()), root.defaults)
            var d = Tapes.parse("dsd ucx chf\nflac nosuch other\npcm duad nosuch\nnosuch ucx other\nhires\n")
            compare(d.dsd.tape, "ucx"); compare(d.dsd.reel, "chf")
            compare(d.flac.tape, "ucx"); compare(d.flac.reel, "other")
            compare(d.pcm.tape, "duad"); compare(d.pcm.reel, "other")
            compare(d.hires.tape, "metal")
            compare(Tapes.write(Tapes.parse(Tapes.write(d))), Tapes.write(d))
            compare(Tapes.write(Tapes.parse("")), root.defaults)
        }

        // 3. the preferences: read, a tape chosen (written, read back), reset, the switch
        function test_3_preferences() {
            var p = prefsWith("on", root.defaults.replace("dsd metal_master metal_master", "dsd ucx chf"))
            compare(p.cassetteEnabled, true)
            compare(p.skinFor("dsd").tape, "ucx")
            compare(p.skinFor("dsd").reel, "chf")
            compare(p.skinFor("mp3_128").tape, "chf")
            var v = p.skinsVersion
            p.setSkin("flac", "metal", "chf")
            verify(p.skinsVersion > v)
            compare(p.skinFor("flac").tape, "metal")
            tryCompare(p, "skinsSaving", false, 3000)
            verify(get("cassette-skins.txt").indexOf("flac metal chf\n") >= 0)
            compare(p.error, "")
            p.resetSkins()
            tryCompare(p, "skinsSaving", false, 3000)
            compare(get("cassette-skins.txt"), root.defaults)
            compare(p.skinFor("dsd").tape, "metal_master")
            p.saveCassetteEnabled(false)
            tryCompare(p, "saving", false, 3000)
            compare(p.cassetteEnabled, false)
            compare(get("cassette-enabled.txt"), "off\n")
            p.destroy()
        }

        // 4. Sony's song: its format picks the tape; the title and artist go where that tape has them
        function test_4_cassette_sony() {
            root.cassetteSettings = prefsWith("on", root.defaults)
            put("brightness", "0\n")
            sonyScreen.meta_data = { play_title: "Rain", artist_name: "Somebody", sound_quality_string: "MP3 128kbps" }
            controls.playState = true
            var c = Qt.createComponent("cassette/Cassette.qml")
            var t = c.createObject(root, { width: 480, height: 800, playerWindow: sonyWindow, metadataSource: sonyScreen })
            t.nativeHold = true
            verify(t.visible)
            compare(t.netOwns, false)
            compare(t.format, "mp3_128")
            var tape = find(t, "cassetteTape"), title = find(t, "cassetteTitle"), artist = find(t, "cassetteArtist")
            verify(String(tape.source).match(/assets\/tape-chf\.png$/), String(tape.source))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels-chf\.png$/))
            compare(title.text, "RAIN"); compare(title.y, 112)
            compare(artist.text, "SOMEBODY"); compare(artist.y, 77); verify(artist.visible)
            compare(t.playing, true)
            // Hi-Res: METALLIC, its label the other way round
            sonyScreen.meta_data = { play_title: "Rain", artist_name: "Somebody", sound_quality_string: "FLAC 96kHz/24bit" }
            compare(t.format, "hires")
            verify(String(tape.source).match(/assets\/tape-metal\.png$/))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels\.png$/))
            compare(title.y, 45); compare(artist.y, 81); compare(title.x, 121)
            // DSD: Metal Master, no artist line, its own reels
            sonyScreen.meta_data = { play_title: "Rain", artist_name: "Somebody", sound_quality_string: "DSD 2.8MHz/1bit" }
            verify(String(tape.source).match(/assets\/tape-metal_master\.png$/))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels-metal_master\.png$/))
            verify(!artist.visible); compare(title.x, 72); compare(title.width, 408)
            // a song whose format is not known yet keeps the tape
            sonyScreen.meta_data = { play_title: "Next", artist_name: "", sound_quality_string: "" }
            compare(t.format, "dsd")
            // the owner's choice for a format
            root.cassetteSettings.setSkin("flac", "ucx_s", "chf")
            sonyScreen.meta_data = { play_title: "CD", artist_name: "Band", sound_quality_string: "FLAC 44.1kHz/16bit" }
            verify(String(tape.source).match(/assets\/tape-ucx_s\.png$/))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels-chf\.png$/))
            compare(title.y, 78); compare(artist.y, 110)
            // Sony's status bar text goes first: on the Walkman the screen's was empty away from the
            // player screen (or another song's) while the bar showed the song's
            sonyWindow.headerArea = sonyHeader
            sonyHeader.soundQualityText = "AIFF 48 kHz / 16 bit"
            compare(t.qualityText, "AIFF 48 kHz / 16 bit")
            compare(t.format, "aiff")
            verify(String(tape.source).match(/assets\/tape-ucx_s\.png$/))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels\.png$/))
            sonyHeader.soundQualityText = "MP3 160 kbps"
            compare(t.format, "mp3_160")
            sonyScreen.meta_data = { play_title: "CD", artist_name: "Band", sound_quality_string: "" }
            compare(t.format, "mp3_160")
            // the bar without text: the screen's
            sonyHeader.soundQualityText = ""
            sonyScreen.meta_data = { play_title: "CD", artist_name: "Band", sound_quality_string: "DSD 5.6MHz/1bit" }
            compare(t.format, "dsd")
            tryVerify(function () { return get("cassette-component.json").indexOf("\"screenQuality\":\"DSD 5.6MHz/1bit\"") >= 0 }, 3000)
            sonyWindow.headerArea = null
            controls.playState = false
            compare(t.playing, false)
            tryCompare(root.cassetteSettings, "skinsSaving", false, 3000)
            t.destroy()
        }

        // 5. The network player's song while it has the output: its title, artist, format and play
        // state (read only while the cassette shows with the screen on); Sony's again after
        function test_5_cassette_network_player() {
            root.cassetteSettings = prefsWith("on", root.defaults)
            put("brightness", "120\n")
            put("net/state.json", JSON.stringify({ st: "playing", owner: "net", src: "url", t: "Stream", a: "Phone", fmt: "FLAC 48 kHz / 24 bit" }))
            sonyScreen.meta_data = { play_title: "Rain", artist_name: "Somebody", sound_quality_string: "MP3 128kbps" }
            controls.playState = false
            var c = Qt.createComponent("cassette/Cassette.qml")
            var t = c.createObject(root, { width: 480, height: 800, playerWindow: sonyWindow, metadataSource: sonyScreen })
            t.nativeHold = true
            tryCompare(t, "displayAwake", true, 3000)
            tryCompare(t, "netOwns", true, 3000)
            compare(t.displayTitle, "STREAM")
            compare(t.displayArtist, "PHONE")
            compare(t.format, "hires")
            compare(t.playing, true)
            verify(String(find(t, "cassetteTape").source).match(/assets\/tape-metal\.png$/))
            // YouTube Music at 256 kbps, paused
            put("net/state.json", JSON.stringify({ st: "paused", owner: "net", src: "yt", t: "Song", a: "Singer", fmt: "AAC 256 kbps" }))
            tryCompare(t, "format", "mp3_256", 3000)
            compare(t.playing, false)
            compare(t.displayTitle, "SONG")
            verify(String(find(t, "cassetteTape").source).match(/assets\/tape-ahf\.png$/))
            // Sony's player takes over: its song and format again
            put("net/state.json", JSON.stringify({ st: "paused", owner: "sony", src: "yt", t: "Song", a: "Singer", fmt: "AAC 256 kbps" }))
            tryCompare(t, "netOwns", false, 3000)
            compare(t.displayTitle, "RAIN")
            compare(t.format, "mp3_128")
            // the diagnostic says which song and tape it showed
            tryVerify(function () { return get("cassette-component.json").indexOf("\"tape\":\"chf\"") >= 0 }, 3000)
            t.destroy()
        }

        // 6. Settings > Cassette Screen: the row says On or Off and opens the page
        function test_6_row() {
            root.cassetteSettings = prefsWith("off", root.defaults)
            var opened = 0
            var screen = Qt.createQmlObject('import QtQuick 2.3; Item { property var modCassettePreferences: null; signal opened(); function openCassettePanel() { opened() } function onReleased() {} function pressedYPosition(y) {} function movingYPosition(y) {} }', root)
            screen.modCassettePreferences = root.cassetteSettings
            screen.opened.connect(function () { opened++ })
            var row = Qt.createComponent("cassette/CassetteRow.qml").createObject(root)
            compare(row.description, "Loading...")
            row.attach(screen)
            compare(row.title, "Cassette Screen")
            compare(row.description, "Off")
            root.cassetteSettings.saveCassetteEnabled(true)
            tryCompare(row, "description", "On", 3000)
            row.clicked()
            compare(opened, 1)
            relang("zh_TW", " ")
            compare(row.title, "卡帶畫面 ")
            compare(row.description, "開啟 ")
            row.destroy(); screen.destroy()
        }

        // 7. The page: the switch, a row per format with its tape; a format's tapes and reels (radio
        // dots) saved at once; Back closes the format first; reset
        function test_7_panel() {
            root.cassetteSettings = prefsWith("on", root.defaults)
            var page = Qt.createComponent("cassette/CassettePanel.qml").createObject(root, { width: 480, height: 800 })
            var sw = find(page, "patchmanCassetteSwitch")
            compare(sw.checked, true)
            compare(sw.description, "Show cassette while HOLD is on")
            var dsd = find(page, "patchmanCassetteFormat_dsd")
            compare(dsd.title, "DSD")
            compare(dsd.value, "Metal Master tape, Metal Master reels")
            verify(String(dsd.picture).match(/assets\/tape-metal_master\.png$/))
            compare(find(page, "patchmanCassetteFormat_flac").value, "UCX tape, Standard reels")
            verify(String(find(page, "patchmanCassetteFormat_flac").picture).match(/assets\/tape\.png$/))
            dsd.tapped()
            compare(page.choosing, "dsd")
            verify(find(page, "patchmanCassetteChooser").visible)
            verify(!find(page, "patchmanCassetteList").visible)
            compare(find(page, "patchmanCassetteTitle").titleText, "DSD")
            verify(find(page, "patchmanCassetteTape_metal_master").chosen)
            verify(!find(page, "patchmanCassetteTape_ucx").chosen)
            find(page, "patchmanCassetteTape_ucx").tapped()
            compare(root.cassetteSettings.skinFor("dsd").tape, "ucx")
            compare(root.cassetteSettings.skinFor("dsd").reel, "metal_master")
            verify(find(page, "patchmanCassetteTape_ucx").chosen)
            find(page, "patchmanCassetteReel_other").tapped()
            compare(root.cassetteSettings.skinFor("dsd").reel, "other")
            verify(find(page, "patchmanCassetteReel_other").chosen)
            tryCompare(root.cassetteSettings, "skinsSaving", false, 3000)
            verify(get("cassette-skins.txt").indexOf("dsd ucx other\n") >= 0)
            // Back: the format's choices close, then the page may close
            compare(page.close(), false)
            compare(page.choosing, "")
            compare(dsd.value, "UCX tape, Standard reels")
            compare(page.close(), true)
            find(page, "patchmanCassetteReset").tapped()
            tryCompare(root.cassetteSettings, "skinsSaving", false, 3000)
            compare(get("cassette-skins.txt"), root.defaults)
            compare(dsd.value, "Metal Master tape, Metal Master reels")
            // the switch
            sw.clicked()
            tryCompare(sw, "checked", false, 3000)
            compare(get("cassette-enabled.txt"), "off\n")
            relang("ja", " ")
            compare(find(page, "patchmanCassetteTitle").titleText, "カセット画面 ")
            compare(find(page, "patchmanCassetteFormat_flac").value, "UCX テープ、標準 リール ")
            page.destroy()
        }

        // 8. r45 (owner's report): a key HOLD blocks makes Sony blink its status bar's HOLD icon (an
        // empty image now and then, the slot keeping its width, as seen on the Walkman); the
        // cassette stays and flashes its own HOLD badge. HOLD off: the slot says undefined, or
        // stays empty longer than a blink's frame.
        function test_8_hold_blink() {
            root.cassetteSettings = prefsWith("on", root.defaults)
            put("brightness", "120\n")
            var icons = Qt.createQmlObject('import QtQuick 2.3; ListModel {}', root)
            icons.append({ ParamAnimationImageRole: "stat_sys_bluetooth.png", ParamIntFrameSize: 23 })
            icons.append({ ParamAnimationImageRole: "stat_notify_hold_on.png", ParamIntFrameSize: 58 })
            var header = Qt.createQmlObject('import QtQuick 2.3; QtObject { property var stateIconList: null; property string soundQualityText: "" }', root)
            header.stateIconList = icons
            sonyWindow.headerArea = header
            var t = Qt.createComponent("cassette/Cassette.qml").createObject(root, { width: 480, height: 800, playerWindow: sonyWindow, metadataSource: sonyScreen })
            tryCompare(t, "visible", true, 1000)
            var badge = find(t, "cassetteHoldBadge")
            verify(!badge.visible)
            for (var i = 0; i < 2; i++) {
                icons.setProperty(1, "ParamAnimationImageRole", "")                       // the blink's empty frame
                wait(60)
                verify(t.visible, "the cassette stays through the blink")
                verify(badge.visible, "its HOLD badge instead")
                icons.setProperty(1, "ParamAnimationImageRole", "stat_notify_hold_on.png")
                wait(60)
                verify(t.visible); verify(badge.visible)
            }
            // Sony's look: its own HOLD mark, blinking on and off (no fading)
            verify(String(badge.source).match(/stat_notify_hold_on\.png$/), String(badge.source))
            icons.setProperty(1, "ParamAnimationImageRole", "")
            wait(30)
            verify(badge.visible)
            tryCompare(badge, "visible", false, 700)                                     // off
            verify(t.holdBlocked && t.visible)
            compare(badge.opacity, 1)
            icons.setProperty(1, "ParamAnimationImageRole", "stat_notify_hold_on.png")
            tryCompare(t, "holdBlocked", false, 3000)                                   // after the blink
            verify(!badge.visible)
            verify(t.visible)
            tryVerify(function () { return get("cassette-component.json").indexOf("\"holdSlot\":1") >= 0 }, 3000)
            icons.setProperty(1, "ParamAnimationImageRole", "undefined")                  // HOLD off
            tryCompare(t, "visible", false, 500)
            verify(!badge.visible)
            // r45: the tape and reels images are let go while the cassette is hidden
            compare(String(find(t, "cassetteTape").source), "")
            compare(String(find(t, "cassetteAtlasTexture").source), "")
            icons.setProperty(1, "ParamAnimationImageRole", "stat_notify_hold_on.png")    // HOLD on again
            tryCompare(t, "visible", true, 500)
            verify(String(find(t, "cassetteTape").source).match(/assets\/tape-chf\.png$/))
            verify(String(find(t, "cassetteAtlasTexture").source).match(/assets\/reels-chf\.png$/))
            icons.setProperty(1, "ParamAnimationImageRole", "")                           // empty for good
            wait(300)
            verify(t.visible)
            tryCompare(t, "visible", false, 2500)
            icons.setProperty(1, "ParamAnimationImageRole", "stat_notify_hold_on.png")
            tryCompare(t, "visible", true, 500)
            icons.remove(1)                                                                // the slot gone
            tryCompare(t, "visible", false, 500)
            t.destroy(); header.destroy(); icons.destroy()
        }

        // 9. r48 (owner, 2026-12-05): the backlight read with one request object, a failed read
        // included (Qt 5.3 keeps every request whose read fails); every half second with the screen
        // off, every second with it on
        function test_9_backlight_reads() {
            root.cassetteSettings = prefsWith("on", root.defaults)
            put("brightness", "0\n")
            controls.playState = true
            var t = Qt.createComponent("cassette/Cassette.qml").createObject(root, { width: 480, height: 800, playerWindow: sonyWindow, metadataSource: sonyScreen })
            t.nativeHold = true
            verify(t.visible)
            var poll = null                                    // (a Timer: among its resources, not its children)
            for (var i = 0; i < t.resources.length; i++) if (t.resources[i].objectName === "cassetteDisplayPoll") poll = t.resources[i]
            verify(poll.running)
            compare(poll.interval, 500)
            wait(1700)                                         // three or four reads, the screen off
            compare(t.displayAwake, false)
            compare(t.readers, 1)
            put("brightness", "120\n")                        // the screen wakes: within half a second
            tryCompare(t, "displayAwake", true, 700)
            compare(poll.interval, 1000)
            t.brightnessUrl = root.dir + "missing"             // a read that fails: the same object
            tryCompare(t, "brightnessWarned", true, 1500)
            compare(t.displayAwake, false)
            t.brightnessUrl = root.dir + "brightness"
            tryCompare(t, "displayAwake", true, 1000)
            compare(t.readers, 1)
            t.destroy()
        }
    }
}
