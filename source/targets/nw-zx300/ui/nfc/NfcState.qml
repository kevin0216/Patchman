import QtQuick 2.3

// NW-ZX300 port r43: the card emulator's state, as `pmnfc serve` writes it
// (/tmp/patchman-nfc/ui/state.json), and the commands it takes (one file each, cmd.0 .. cmd.7,
// written one at a time, as the Wi-Fi state does): refresh, emulate <name>, stop, and (r43) add <name>
// with the card's lines (a card made on the Walkman; its result in "add", counted by "addSeq"), open
// <name> (its file, in "open"), edit <old> with the new name and lines, remove <name>, and (r45)
// screen-off on|off (emulation with the screen off, in "screenOff").
// The top bar has one too (RightCluster.qml: the emulation mark), which sends nothing on its own.
//
// state.json: { "nfc": "off|idle|emulating|error", "active": "<card name>", "message": "<NfcText key>",
//               "cards": [ { "name": "...", "type": "felica|invalid", "id": "..." }, ... ],
//               "add": "<NfcText key>", "addSeq": N, "read": { "seq": N, "state": "...", "idm": "...", "type": "..." },
//               "screenOff": true|false }
// (a local build's helper may add its own fields: `raw` has the whole state)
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
    property string addResult: ""         // r43: the last add's result ("Card added" or why not)
    property int addSeq: 0                // counts pmnfc's adds, so a form knows its answer came
    // r43: reading a card held to the N mark (pmnfc `read`): its number, state and the card read
    property int readSeq: 0
    property string readState: ""         // waiting, done, cancelled, nfc-off, busy, timeout, unavailable
    property string readIdm: ""
    property string readType: ""
    property string readSystem: ""        // the card's system code (as read)
    property int openSeq: 0               // r43: the last `open` answered: its card's name and file text
    property string openName: ""
    property string openText: ""
    property var raw: ({})                // the whole state.json as last read
    property bool screenOff: false        // r45: the card stays emulated with the screen off
    property int reads: 0                 // r45: how many times another reader has read the emulated card
    signal applied()                      // r45: a state taken in (every field set)

    readonly property bool emulating: phase === "emulating"
    readonly property bool radioOff: installed && phase === "off"   // only once the helper has said so

    property int _seq: 0

    function send(cmd) {
        var x = new XMLHttpRequest()
        x.open("PUT", commandUrl + "." + (_seq++ % 8))
        x.send(cmd)
    }
    function emulate(name) { send("emulate " + name) }
    function stop() { send("stop") }
    // r43: a card made on the Walkman: its name and its card file's lines (pmnfc checks and writes it)
    function add(name, lines) { send("add " + name + "\n" + lines) }
    function read() { send("read") }
    function readStop() { send("read-stop") }
    // r43 (owner's request): a card's menu: its file for the edit form, saved again, removed
    function open(name) { send("open " + name) }
    function edit(oldName, name, lines) { send("edit " + oldName + "\n" + name + "\n" + lines) }
    function remove(name) { send("remove " + name) }
    // r45 (owner's request): emulation with the screen off (the page's Options menu); shown at once
    function setScreenOff(on) { screenOff = on; _screenOffSent = on ? 1 : 0; send("screen-off " + (on ? "on" : "off")) }
    property int _screenOffSent: -1      // (a state read before the helper took it does not undo it)
    Component.onCompleted: if (refreshOnStart) send("refresh")   // cards copied from a computer since last time

    function apply(text) {
        var s
        try { s = JSON.parse(text) } catch (e) { return }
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
        readSeq = r.seq || 0                  // last: a form seeing the new number sees its state and card
        var o = s.open || {}
        openName = o.name || ""
        openText = o.text || ""
        openSeq = o.seq || 0                  // (last, as readSeq)
        reads = s.reads || 0
        applied()
    }

    // One request object, reopened for each read (r42): Qt 5.3 keeps every request whose file:// read
    // fails (no state.json before pmnfc has written one), so a new one each time grew the player.
    // r43: reopened whatever its state, as NetState's is: on the player a failed read never reaches
    // DONE, so waiting for it (as before) stopped the top bar's copy, made at boot before pmnfc wrote
    // state.json, for good (its emulation mark never came).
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
