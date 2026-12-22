import QtQuick 2.3

// Card emulator state from `pmnfc serve` and its commands
Item {
    id: nfc
    objectName: "patchmanNfcState"
    visible: false
    property string stateUrl: "file:///tmp/patchman-nfc/ui/state.json"
    property string commandUrl: "file:///tmp/patchman-nfc/ui/cmd"
    property int interval: 1500
    property bool active: true
    property bool refreshOnStart: true    // ask for the card list once loaded (the page; not the top bar)

    property bool installed: false        // the helper has written a state
    property string phase: "off"          // off, idle, emulating, error
    property string activeCard: ""
    property string message: ""
    property var cards: []
    property string addResult: ""         // the last add's result ("Card added" or why not)
    property int addSeq: 0                // counts pmnfc's adds, so a form knows its answer came
    // Reading a card held to the N mark (pmnfc `read`)
    property int readSeq: 0
    property string readState: ""         // waiting, done, cancelled, nfc-off, busy, timeout, unavailable
    property string readIdm: ""
    property string readType: ""
    property string readSystem: ""        // the card's system code (as read)
    property int openSeq: 0               // the last `open` answered: its card's name and file text
    property string openName: ""
    property string openText: ""
    property var raw: ({})                // the whole state.json as last read
    property bool screenOff: false        // card stays emulated with the screen off
    property int reads: 0                 // times another reader read the emulated card
    signal applied()                      // state taken in (every field set)

    readonly property bool emulating: phase === "emulating"
    readonly property bool radioOff: installed && phase === "off"   // only once the helper says so

    property int _seq: 0

    function send(cmd) {
        var x = new XMLHttpRequest()
        x.open("PUT", commandUrl + "." + (_seq++ % 8))
        x.send(cmd)
    }
    function emulate(name) { send("emulate " + name) }
    function stop() { send("stop") }
    // Card made on the Walkman: name and card file lines
    function add(name, lines) { send("add " + name + "\n" + lines) }
    function read() { send("read") }
    function readStop() { send("read-stop") }
    // Card menu: its file for the edit form, save again, remove
    function open(name) { send("open " + name) }
    function edit(oldName, name, lines) { send("edit " + oldName + "\n" + name + "\n" + lines) }
    function remove(name) { send("remove " + name) }
    // Emulation with the screen off (page Options menu), shown at once
    function setScreenOff(on) { screenOff = on; _screenOffSent = on ? 1 : 0; send("screen-off " + (on ? "on" : "off")) }
    property int _screenOffSent: -1      // a state read before the helper took it doesn't undo it
    Component.onCompleted: if (refreshOnStart) send("refresh")   // cards copied from a computer since last time

    property string lastText: ""
    function apply(text) {
        if (installed && text === lastText) return
        var s
        try { s = JSON.parse(text) } catch (e) { return }
        lastText = text
        installed = true
        phase = s.nfc || "off"
        activeCard = s.active || ""
        message = s.message || ""
        cards = s.cards || []
        addResult = s.add || ""
        addSeq = s.addSeq || 0
        var off = s.screenOff === true
        if (_screenOffSent < 0 || off === (_screenOffSent === 1)) { screenOff = off; _screenOffSent = -1 }
        var r = s.read || {}
        readIdm = r.idm || ""
        readType = r.type || ""
        readSystem = r.system || ""
        raw = s
        readState = r.state || ""
        readSeq = r.seq || 0                  // last, so a form seeing the new number sees its state and card
        var o = s.open || {}
        openName = o.name || ""
        openText = o.text || ""
        openSeq = o.seq || 0                  // last, as readSeq
        reads = s.reads || 0
        applied()
    }

    // Reuse one request whatever its state (failed reads never finish)
    property var reader: null
    function poll() {
        var x = reader || new XMLHttpRequest()
        reader = x
        x.onreadystatechange = function() {
            if (x.readyState === XMLHttpRequest.DONE && x.responseText) nfc.apply(x.responseText)
        }
        x.open("GET", stateUrl + "?r=" + Date.now())
        x.send()
    }

    Timer {
        interval: nfc.interval
        running: nfc.active
        repeat: true
        triggeredOnStart: true
        onTriggered: nfc.poll()
    }
}
