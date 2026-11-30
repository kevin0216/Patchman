import QtQuick 2.3
import "WifiText.js" as Tw

// NW-ZX300 port: the Wi-Fi state, as Patchman's wifid writes it (/tmp/patchman-wifi/ui/wifi.json),
// and the commands it takes (one file each, cmd.0 .. cmd.7, written one at a time). Shared by the
// Settings rows, the Wi-Fi page and the top-bar icon; each keeps its own copy.
Item {
    id: wifi
    objectName: "patchmanWifiState"
    visible: false
    property string stateUrl: "file:///tmp/patchman-wifi/ui/wifi.json"
    property string commandUrl: "file:///tmp/patchman-wifi/ui/cmd"
    property int interval: 3000          // how often to read the state
    property bool active: true

    property bool installed: false       // wifid has written a state
    property bool radioEnabled: false    // the user's switch
    property string phase: "off"         // off, starting, on, connecting, connected
    property string busy: ""
    property string message: ""
    property string ssid: ""
    property string hex: ""
    property int signal: 0
    property int level: 0                // 1..4 while connected (Sony's status icon levels)
    property int freq: 0                 // r40: the link's frequency in MHz while connected (wifid)
    readonly property bool fiveGHz: connected && freq >= 4900   // (the icons' "5", WifiFiveMark.qml)
    property string ip: ""
    property bool scanning: false
    property var networks: []
    property var saved: []
    readonly property bool connected: phase === "connected"
    readonly property bool radioOn: phase === "on" || phase === "connecting" || phase === "connected"
    // r37: + viewstyle.empty_string so the text follows Sony's language once its translator loads
    // (Settings is built before it; the row's own binding re-reading this property is not enough)
    readonly property string summary: (!installed ? ""
        : phase === "starting" ? Tw.t("Turning on…")
        : !radioEnabled || phase === "off" ? Tw.t("Off")
        : connected ? ssid
        : phase === "connecting" ? (ssid.length ? Tw.t("Connecting to %1…", ssid) : Tw.t("Connecting…"))
        : Tw.t("Not connected")) + (typeof viewstyle !== "undefined" ? viewstyle.empty_string : "")

    // r41: quick reads (700 ms) for `fastFor` ms after each command, as meant: until r41 an int held
    // Date.now() + 15 s, which does not fit in an int, so they never happened
    property bool fast: false
    property int fastFor: 8000
    // r41: the lists as last assigned (JSON): assigned again only when they change (WifiPanel's list
    // rebuilt its rows on every read, though the signal is all that moves)
    property var networksText: "[]"
    property var savedText: "[]"
    property var request: null
    property var queue: []
    property bool writing: false
    property int sequence: 0

    function apply(text) {
        var s
        try { s = JSON.parse(text) } catch (e) { return }
        if (!s || s.installed !== true) return
        installed = true
        radioEnabled = !!s.enabled
        phase = String(s.state || "off")
        busy = String(s.busy || "")
        message = String(s.message || "")
        ssid = String(s.ssid || "")
        hex = String(s.hex || "")
        signal = Number(s.signal) || 0
        level = Number(s.level) || 0
        freq = Number(s.freq) || 0
        ip = String(s.ip || "")
        scanning = !!s.scanning
        var n = s.networks || [], v = s.saved || []
        var nText = JSON.stringify(n), vText = JSON.stringify(v)
        if (nText !== networksText) { networksText = nText; networks = n }
        if (vText !== savedText) { savedText = vText; saved = v }
    }
    function refresh() {
        // r42: one request object, reopened for each read (Qt 5.3 keeps every request whose file:// read fails)
        if (request && request.readyState !== XMLHttpRequest.DONE && request.readyState !== XMLHttpRequest.UNSENT) return
        var xhr = request || new XMLHttpRequest()
        request = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            if (xhr.responseText.length) apply(xhr.responseText)
            else installed = false
        }
        xhr.open("GET", stateUrl + "?r=" + Date.now())
        xhr.send()
    }
    // Commands: "on", "off", "scan", "join\n<hex>\n<password>", "connect\n<hex>", "forget\n<hex>".
    function send(text) {
        queue.push(text)
        fast = true
        fastOff.restart()
        poll.restart()
        flush()
    }
    function flush() {
        if (writing || queue.length === 0) return
        writing = true
        var text = queue.shift()
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            writing = false
            flush()
        }
        xhr.open("PUT", commandUrl + "." + (sequence++ % 8))
        xhr.send(text + "\n")
    }
    function turnOn() { send("on") }
    function turnOff() { send("off") }
    function scan() { send("scan") }
    function join(networkHex, password) { send("join\n" + networkHex + "\n" + password) }
    function connectTo(networkHex) { send("connect\n" + networkHex) }
    function forget(networkHex) { send("forget\n" + networkHex) }
    function isSaved(networkHex) {
        for (var i = 0; i < saved.length; i++) if (saved[i].hex === networkHex) return true
        return false
    }

    Timer {
        id: poll
        interval: wifi.fast || wifi.busy.length || wifi.scanning || wifi.phase === "starting" || wifi.phase === "connecting" ? 700 : wifi.interval
        running: wifi.active
        repeat: true
        triggeredOnStart: true
        onTriggered: wifi.refresh()
    }
    Timer { id: fastOff; interval: wifi.fastFor; onTriggered: wifi.fast = false }
    Component.onDestruction: if (request) request.abort()
}
