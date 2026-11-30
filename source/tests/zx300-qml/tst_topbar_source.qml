import QtQuick 2.3
import QtTest 1.0
import "topbar"

// Host test for the ZX300 top bar's source (r41): the right cluster (RightCluster and PlaybackGlyph as
// the overlay patches them) shows the source that last started playing, paused or not, until the other
// one starts: netplayd's "owner" in state.json when it is there, else the network player starting to
// play or Sony's own play icon coming on; "sony" at start-up unless the network player plays. Its play
// glyph and the format the status bar shows (netFormat, netHiRes) follow it. Run from the fixture
// prepare-topbar-source.py writes, with QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1
// (Qt 5.15). netplayd is played by state/state.json; Sony's player by its status icon model.
Item {
    id: root
    width: 480
    height: 200
    readonly property string dir: Qt.resolvedUrl("state/")
    readonly property string play: "stat_notify_audio_track_play.png"
    readonly property string pause: "stat_notify_audio_track_pause.png"
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ LL: 36, L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464", Y1: "#ffd200" })
        property var bgcolor: ({ D1: "#000000" })
    }
    function put(name, text) {
        var x = new XMLHttpRequest()
        x.open("PUT", dir + name)
        x.send(text)
    }
    // netplayd's state.json; `owner` only when given
    function stateJson(extra) {
        var s = { st: "paused", src: "yt", t: "Song A", a: "Artist A", al: "Album A", artf: "", pos: 12.5, dur: 200,
                  idx: 0, qlen: 3, msg: "", fmt: "AAC 256 kbps", hires: false, want: 1, vol: 100, mute: false, uri: "", seq: 1,
                  out: "sony", dlna: true, dlnaName: "Walkman NW-ZX300", net: true }
        for (var k in extra) s[k] = extra[k]
        return JSON.stringify(s)
    }
    ListModel {
        id: sonyStatus
        ListElement { QmlIntRole: 1; ParamAnimationImageRole: "stat_notify_audio_track_pause.png"; ParamIntFrameSize: 1; ParamQvariantRole: 0 }
    }
    QtObject {
        id: fakeHeader
        property var stateIconList: sonyStatus
        property int volume: 30
        property string volumeDisplayType: "Numeric"
        property bool isVolPopupOpen: false
        property bool visibleVolumeChange: false
        property bool isChgPlusVolume: false
        property bool isHighGain: false
    }
    Component { id: clusterComponent; RightCluster { } }

    TestCase {
        name: "TopBarSource"
        when: windowShown
        property var c: null
        property var glyph: null
        // the cluster with netplayd saying `json` (read from the fixture: the first read, to the host's
        // /tmp, finds nothing) and Sony's player showing `sonyIcon`
        function make(json, sonyIcon) {
            put("state.json", json)
            sonyStatus.setProperty(0, "ParamAnimationImageRole", sonyIcon)
            c = clusterComponent.createObject(root, { headerValues: fakeHeader, imagePath: Qt.resolvedUrl("net/images/") })
            verify(c !== null)
            findChild(c, "compactNetState").dir = dir
            glyph = findChild(c, "compactPlaybackGlyph")
            tryVerify(function () { return findChild(c, "compactNetState").installed }, 3000, "netplayd read")
        }
        function cleanup() {
            if (c) c.destroy()
            c = null
            while (sonyStatus.count > 1) sonyStatus.remove(1)
            sonyStatus.setProperty(0, "ParamAnimationImageRole", root.pause)
        }
        function sony(icon) { sonyStatus.setProperty(0, "ParamAnimationImageRole", icon) }
        function net(extra) { put("state.json", stateJson(extra)) }
        // the bar shows Sony's player: Sony's own glyph, no network format (the status bar's own text)
        function showsSony(icon, what) {
            tryCompare(c, "owner", "sony", 3000, what)
            compare(c.netFormat, "", what + ": Sony's format text")
            verify(!c.netHiRes, what)
            tryCompare(glyph, "nativeName", icon, 1000, what + ": Sony's glyph")
        }
        function showsNet(icon, fmt, what) {
            tryCompare(c, "owner", "net", 3000, what)
            tryCompare(c, "netFormat", fmt, 3000, what + ": the network player's format")
            tryCompare(glyph, "nativeName", icon, 3000, what + ": the network player's glyph")
        }

        // r42 (owner): Sony's processing mark right after the Wi-Fi mark (ActivityMark.qml): Sony's own
        // frame while Sony shows it (the library being updated), and its eight frames while the network
        // player waits for the network or downloads a song to keep; no room taken otherwise
        function test_6_activity_mark() {
            make(stateJson({ st: "playing" }), root.play)
            var m = findChild(c, "compactActivity")
            verify(m !== null)
            verify(!m.active)
            compare(m.width, 0)
            var w = findChild(c, "compactWireless"), v = findChild(c, "compactVolume")
            var kids = c.children, iw = -1, im = -1, iv = -1
            for (var i = 0; i < kids.length; i++) {
                if (kids[i] === w) iw = i
                if (kids[i] === m) im = i
                if (kids[i] === v) iv = i
            }
            verify(iw >= 0 && iw < im && im < iv, "after the Wi-Fi row, before the volume")
            net({ st: "playing", caching: true })
            tryVerify(function () { return m.active }, 3000, "a song being kept")
            verify(/stat_sys_processing_anim[1-8]\.png$/.test(String(m.source)), String(m.source))
            var f0 = m.frame
            tryVerify(function () { return m.frame !== f0 }, 1000, "it moves")
            net({ st: "playing", caching: false, buffering: true })
            wait(1500)
            verify(m.active, "waiting for the network")
            net({ st: "playing" })
            tryVerify(function () { return !m.active }, 3000, "nothing: gone")
            // Sony's library update: Sony's own frames, as Sony moves them
            sonyStatus.append({ QmlIntRole: 1, ParamAnimationImageRole: "stat_sys_processing_anim3.png", ParamIntFrameSize: 24, ParamQvariantRole: 0 })
            tryCompare(m, "sonyFrame", "stat_sys_processing_anim3.png", 1000)
            verify(String(m.source).indexOf("stat_sys_processing_anim3.png") >= 0)
            sonyStatus.setProperty(1, "ParamAnimationImageRole", "stat_sys_processing_anim4.png")
            tryCompare(m, "sonyFrame", "stat_sys_processing_anim4.png", 1000)
            sonyStatus.remove(1)
            tryCompare(m, "sonyFrame", "", 1000)
            verify(!m.active)
        }

        function test_1_start_up() {
            // netplayd paused (no owner field): Sony's player
            make(stateJson({}), root.pause)
            showsSony(root.pause, "start-up, the network player paused")
            wait(1500)
            compare(c.owner, "sony", "stays")
            c.destroy()
            // netplayd playing: the network player
            make(stateJson({ st: "playing", fmt: "FLAC 96kHz/24bit", hires: true }), root.pause)
            showsNet(root.play, "FLAC 96kHz/24bit", "start-up, the network player playing")
            verify(c.netHiRes)
        }

        // no owner field (an older netplayd): the cluster sees the starts itself
        function test_2_fallback_last_started() {
            make(stateJson({ st: "playing" }), root.pause)
            showsNet(root.play, "AAC 256 kbps", "the network player plays")
            net({ st: "paused" })
            showsNet(root.pause, "AAC 256 kbps", "the network player paused: still the network player")
            // Sony's player starts while the network player is paused: Sony's at once
            sony(root.play)
            showsSony(root.play, "Sony's player plays")
            wait(1500)
            compare(c.owner, "sony", "the paused network player does not take it back")
            sony(root.pause)
            showsSony(root.pause, "Sony's player paused: still Sony's")
            wait(1500)
            compare(c.netFormat, "")
            // the network player starts (a new track): it again
            net({ st: "playing", seq: 2, fmt: "OPUS 160 kbps" })
            showsNet(root.play, "OPUS 160 kbps", "the network player plays again")
            net({ st: "paused", seq: 2, fmt: "OPUS 160 kbps" })
            showsNet(root.pause, "OPUS 160 kbps", "paused: still the network player")
            // stopped: nothing of its own to show, Sony's
            net({ st: "stopped", fmt: "" })
            tryCompare(c, "netFormat", "", 5000)
            tryCompare(glyph, "nativeName", root.pause, 3000)
        }

        // netplayd's owner: followed whatever else says
        function test_3_owner_field() {
            make(stateJson({ st: "paused", owner: "sony" }), root.play)
            showsSony(root.play, "owner sony, the network player paused: Sony's glyph and format")
            sony(root.pause)
            showsSony(root.pause, "owner sony, Sony's player paused")
            net({ st: "playing", owner: "net", seq: 3, fmt: "AAC 128 kbps" })
            showsNet(root.play, "AAC 128 kbps", "owner net")
            net({ st: "paused", owner: "net", seq: 3, fmt: "AAC 128 kbps" })
            showsNet(root.pause, "AAC 128 kbps", "owner net, paused")
            sony(root.play)
            wait(1500)
            compare(c.owner, "net", "owner net: Sony's icon alone does not take it")
            net({ st: "paused", owner: "sony", seq: 3, fmt: "AAC 128 kbps" })
            showsSony(root.play, "owner sony again")
            // the owner field gone (netplayd restarted, older): the last start seen (Sony's icon came on)
            net({ st: "paused", seq: 3, fmt: "AAC 128 kbps" })
            wait(1500)
            compare(c.owner, "sony")
        }

        // r41: netplayd's "usbdac" (Sony's USB DAC mode has the output, the network player paused for
        // it): Sony's side, Sony's own glyph and format text (Sony's USB DAC format line), whatever
        // started last. NetState reads it as "sony"; read as an unknown value, the cluster fell back to
        // the last start it had seen, the network player's, and showed YouTube's format over USB DAC.
        function test_4_usbdac_owner() {
            make(stateJson({ st: "playing", owner: "net", seq: 4, fmt: "AAC 256 kbps" }), root.pause)
            showsNet(root.play, "AAC 256 kbps", "the network player plays")
            net({ st: "paused", owner: "usbdac", seq: 5, fmt: "AAC 256 kbps" })
            tryCompare(findChild(c, "compactNetState"), "usbDac", true, 3000)
            showsSony(root.pause, "USB DAC mode")
            wait(1500)
            compare(c.owner, "sony", "stays Sony's")
            compare(c.netFormat, "")
            // USB DAC mode ends (netplayd: "sony"), then the owner plays YouTube again from its page
            net({ st: "paused", owner: "sony", seq: 6, fmt: "AAC 256 kbps" })
            tryCompare(findChild(c, "compactNetState"), "usbDac", false, 3000)
            showsSony(root.pause, "after USB DAC mode")
            net({ st: "playing", owner: "net", seq: 7, fmt: "AAC 256 kbps" })
            showsNet(root.play, "AAC 256 kbps", "played again from its page")
        }

        // r41: netplayd's "btrx" (Sony's Bluetooth receiver has the output, the network player paused
        // for it): Sony's own status bar, as for "usbdac"
        function test_5_btrx_owner() {
            make(stateJson({ st: "playing", owner: "net", seq: 8, fmt: "AAC 256 kbps" }), root.pause)
            showsNet(root.play, "AAC 256 kbps", "the network player plays")
            net({ st: "paused", owner: "btrx", seq: 9, fmt: "AAC 256 kbps" })
            tryCompare(findChild(c, "compactNetState"), "btReceiver", true, 3000)
            showsSony(root.pause, "the Bluetooth receiver")
            wait(1500)
            compare(c.owner, "sony", "stays Sony's")
            compare(c.netFormat, "")
            net({ st: "paused", owner: "sony", seq: 10, fmt: "AAC 256 kbps" })
            tryCompare(findChild(c, "compactNetState"), "btReceiver", false, 3000)
            showsSony(root.pause, "after the Bluetooth receiver")
            net({ st: "playing", owner: "net", seq: 11, fmt: "AAC 256 kbps" })
            showsNet(root.play, "AAC 256 kbps", "played again from its page")
        }
    }
}
