import QtQuick 2.3

// DSEE Ultimate and Bluetooth effects switches
Item {
    id: state
    property string url: "file:///data/sony-peq/runtime/dsee-ultimate.txt"
    property bool defaultOn: false
    property bool on: defaultOn
    property bool known: false
    // Keep requests referenced until done (else collected)
    property var reader: null
    property var writer: null
    // Drop reads started before the last set() or during a write
    property int serial: 0
    function read() {
        if (writer && writer.readyState !== XMLHttpRequest.DONE) return
        // Qt 5.3 keeps every failed file:// request, so reuse one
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
