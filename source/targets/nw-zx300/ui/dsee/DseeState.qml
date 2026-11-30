import QtQuick 2.3

// NW-ZX300 port: the DSEE Ultimate switch (r36), shared by the Settings row and Sony's two DSEE HX
// screens. One file, also read by libpm_dsee.so (native/dsee.cpp) in Sony's sound service:
// "1" runs DSEE HX on the NW-ZX500's DSEE AI engine, "0" keeps Sony's DSEE HX. A missing or
// unreadable file reads as off, like the sound service does.
// r37: Sony keeps its screens alive, so the file is read again whenever the screen is shown and
// every second while it is visible: a change made on another screen shows at once.
// r40: also the Bluetooth sound effects switch (bt-effects.txt, `defaultOn`: on unless "0").
Item {
    id: state
    property string url: "file:///data/sony-peq/runtime/dsee-ultimate.txt"
    property bool defaultOn: false
    property bool on: defaultOn
    property bool known: false
    // The requests are kept until they finish: a request only a local variable refers to can be
    // collected, and so cancelled, before it is done.
    property var reader: null
    property var writer: null
    // A read that started before the last set() is stale: its answer is dropped, and no read
    // starts while a write is still on its way, so a tap is never undone by the file as it was.
    property int serial: 0
    function read() {
        if (writer && writer.readyState !== XMLHttpRequest.DONE) return
        // r42: one request object, reopened for each read (Qt 5.3 keeps every request whose file:// read fails)
        if (reader && reader.readyState !== XMLHttpRequest.DONE && reader.readyState !== XMLHttpRequest.UNSENT) return
        var xhr = reader || new XMLHttpRequest()
        var mine = ++serial
        reader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || mine !== state.serial) return
            var c = xhr.responseText.charAt(0)
            state.on = state.defaultOn ? c !== "0" : c === "1"
            state.known = true
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
    }
    function set(value) {
        on = value
        known = true
        serial++
        var xhr = new XMLHttpRequest()
        writer = xhr
        xhr.open("PUT", url)
        xhr.send(value ? "1\n" : "0\n")
    }
    onVisibleChanged: if (visible) read()
    Timer { interval: 1000; repeat: true; running: state.visible; onTriggered: state.read() }
    Component.onCompleted: read()
}
