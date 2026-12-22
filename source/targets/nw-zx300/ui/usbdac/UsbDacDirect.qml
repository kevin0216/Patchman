import QtQuick 2.3
import "UsbDacShared.js" as S

// Force Sony's Direct Source on while USB DAC plays via llusbdac
Item {
    id: pm
    objectName: "patchmanUsbDacDirectLock"
    property string url: "file:///sys/module/llusbdac/parameters/state"
    property string saveUrl: "file:///data/sony-peq/runtime/usb-dac-srcdirect.txt"
    property bool on: false
    property var panel: null     // Sony's switch panel
    property var button: null    // Sony's SourceDirectSwitchButton
    property var inner: null     // its SCmnSwitchButton
    property var reader: null
    property var saver: null
    property bool keeps: false   // watches while hidden
    Component.onDestruction: S.release(pm)

    function attach(p, b) {
        panel = p
        button = b
        inner = null
        for (var i = 0; b && i < b.children.length; i++)
            if (b.children[i].grooveDisabledUrl !== undefined)
                inner = b.children[i]
        if (on) apply()
        S.attach(pm)
        read()
    }
    function read() {
        // Qt 5.3 keeps every failed file:// request, so reuse one per reader
        var xhr = reader || new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var c = xhr.responseText.charAt(0)
            pm.on = c >= "1" && c <= "3"
            pm.reconcile()
        }
        xhr.open("GET", url)
        xhr.send()
        if (panel && !S.loaded && !S.reading) {
            S.reading = true
            var f = new XMLHttpRequest()
            // No file (never forced) may never answer
            noFile.start()
            f.onreadystatechange = function() {
                if (f.readyState !== XMLHttpRequest.DONE || S.loaded) return
                var v = f.responseText.charAt(0)
                S.prev = v === "1" ? true : (v === "0" ? false : null)
                S.loaded = true
                pm.reconcile()
            }
            f.open("GET", saveUrl)
            f.send()
        }
    }
    Timer {
        id: noFile
        interval: 3000
        onTriggered: if (!S.loaded) { S.loaded = true; pm.reconcile() }
    }
    function save(v) {
        var x = new XMLHttpRequest()
        saver = x
        x.open("PUT", saveUrl)
        x.send(v === null ? "" : (v ? "1\n" : "0\n"))
    }
    function ask(v) {
        S.last = Date.now()
        panel.directSoundChanged(v)
    }
    // Direct Source on while llusbdac plays, the user's setting otherwise
    function reconcile() {
        if (!panel || !S.loaded) return
        if (on) {
            if (S.prev === null) {
                S.prev = panel.is_direct_sound
                save(S.prev)
                if (!S.prev) ask(true)
            } else if (!panel.is_direct_sound && Date.now() - S.last > 5000) {
                ask(true)
            }
        } else if (S.prev !== null) {
            var want = S.prev
            S.prev = null
            save(null)
            if (panel.is_direct_sound !== want) ask(want)
        }
    }
    function apply() {
        if (!panel || !button) return
        if (on) {
            button.enabled = false
            button.checked = true
            if (inner) inner.checked = true
        } else {
            button.enabled = Qt.binding(function() { return pm.panel.is_enable_direct_sound })
            button.checked = panel.is_direct_sound
            if (inner) inner.checked = Qt.binding(function() { return pm.button.checked && pm.button.enabled })
        }
    }
    onOnChanged: apply()
    // Sony resets the switch when the setting changes, so hold it on meanwhile
    Connections {
        target: pm.button
        ignoreUnknownSignals: true
        onCheckedChanged: if (pm.on && !pm.button.checked) pm.button.checked = true
    }
    Connections {
        target: pm.inner
        ignoreUnknownSignals: true
        onCheckedChanged: if (pm.on && !pm.inner.checked) pm.inner.checked = true
    }
    // One keeps watching while hidden, so the setting always comes back
    Timer {
        interval: !pm.panel ? 1000 : pm.visible || pm.on ? 2000 : 5000
        repeat: true
        running: pm.keeps || pm.visible
        triggeredOnStart: true
        onTriggered: pm.read()
    }
}
