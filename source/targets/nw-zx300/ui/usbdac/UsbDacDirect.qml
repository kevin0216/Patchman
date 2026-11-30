import QtQuick 2.3
import "UsbDacShared.js" as S

// NW-ZX300 port r40: Sony's Direct Source while USB DAC mode plays through llusbdac (Direct on, on
// Sony's USB DAC screen). None of Sony's sound processing applies to llusbdac, so Sony's own
// Direct Source is switched on for that time, and its controls are locked; afterwards the user's
// setting comes back.
//
// `on` is true while llusbdac's own path is bound: its state file reads 1 to 3 (0 otherwise; no
// file, no llusbdac).
//
// Sony's switch panel (0x5fc962) calls attach(panel, button). The panel exists in the player
// window, the USB DAC window and on the sound settings pages; its signal directSoundChanged(bool)
// goes to Sony's own C++ (SoundEffect::SetSourceDirect), which updates every screen as Sony does:
// the overlay on the sound settings pages, Settings' greyed Sound Settings entry. So, through any
// panel:
// - when `on` begins, the user's setting is saved (/data/sony-peq/runtime/usb-dac-srcdirect.txt,
//   "0" or "1"; it survives a restart of the app) and Direct Source is switched on;
// - while `on`, the panel's switch is disabled and drawn on (Sony's button draws itself off when
//   disabled, checked && enabled: the switch inside it is held on);
// - when `on` ends, the saved setting is set again and the file emptied.
// UsbDacShared.js makes the save and the restore happen once for all the panels.
// Settings (0x649c14) only binds its Direct Source row to `on` (disabled, box kept visible).
Item {
    id: pm
    objectName: "patchmanUsbDacDirectLock"
    property string url: "file:///sys/module/llusbdac/parameters/state"
    property string saveUrl: "file:///data/sony-peq/runtime/usb-dac-srcdirect.txt"
    property bool on: false
    property var panel: null     // Sony's panel: is_direct_sound, is_enable_direct_sound, directSoundChanged()
    property var button: null    // Sony's SourceDirectSwitchButton
    property var inner: null     // its SCmnSwitchButton
    property var reader: null
    property var saver: null

    function attach(p, b) {
        panel = p
        button = b
        inner = null
        for (var i = 0; b && i < b.children.length; i++)
            if (b.children[i].grooveDisabledUrl !== undefined)
                inner = b.children[i]
        if (on) apply()
        read()
    }
    function read() {
        if (reader && reader.readyState !== XMLHttpRequest.DONE) return
        // r42: one request object per reader, reopened for each read: Qt 5.3 keeps every request whose
        // file:// read fails (the module not loaded), so a new one each time grew the player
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
            f.onreadystatechange = function() {
                if (f.readyState !== XMLHttpRequest.DONE) return
                var v = f.responseText.charAt(0)
                S.prev = v === "1" ? true : (v === "0" ? false : null)
                S.loaded = true
                pm.reconcile()
            }
            f.open("GET", saveUrl)
            f.send()
        }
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
    // Sony's Direct Source follows llusbdac: on while it plays, the user's own setting otherwise.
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
    // Sony sets the switch from its setting when the setting changes: held on meanwhile.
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
    // A panel keeps watching while hidden (the player window's and the USB DAC window's are hidden
    // most of the time), so the setting comes back when USB DAC mode ends wherever the user is.
    Timer {
        interval: pm.panel ? 2000 : 1000
        repeat: true
        running: pm.panel !== null || pm.visible
        triggeredOnStart: true
        onTriggered: pm.read()
    }
}
