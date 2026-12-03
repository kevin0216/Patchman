import QtQuick 2.3
import "file:///system/vendor/sony-peq/ui/cassette/Tapes.js" as Tapes

// Nextman r45: v1.5.1's CassettePreferences.qml (the main window loads it, as cassetteSettings) with
// the tape and reels for each format (owner's request, from Wampy). The switch is v1.5.1's, in
// cassette-enabled.txt ("on"/"off"); the tapes are in cassette-skins.txt, a line per format
// ("FORMAT TAPE REELS", Tapes.js), which install.sh writes with Wampy's choices. Both are read back
// after each save. skinsVersion changes whenever the tapes do (bindings on skinFor follow it).
Item {
    id: preferences
    property string preferenceUrl: "file:///data/sony-peq/runtime/cassette-enabled.txt"
    property string skinsUrl: "file:///data/sony-peq/runtime/cassette-skins.txt"
    property bool ready: false
    property bool saving: false
    property bool cassetteEnabled: false
    property string error: ""
    property int generation: 0
    property var request: null
    property var skins: Tapes.defaults()
    property int skinsVersion: 0
    property bool skinsSaving: false
    property int skinsGeneration: 0

    function read(url, done) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                done(xhr.responseText.replace(/^\s+|\s+$/g, ""))
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
        return xhr
    }
    function load() {
        var serial = ++generation
        timeout.start()
        request = read(preferenceUrl, function(value) {
            if (preferences.generation !== serial) return
            timeout.stop()
            preferences.cassetteEnabled = value === "on"
            preferences.error = value === "on" || value === "off" ? "" : "Cannot read cassette setting. Choose On or Off to save it."
            preferences.ready = true
        })
        loadSkins()
    }
    function saveCassetteEnabled(value) {
        if (!ready || saving) return
        saving = true
        error = ""
        var serial = ++generation
        var body = value ? "on" : "off"
        var xhr = new XMLHttpRequest()
        request = xhr
        timeout.start()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || !preferences.saving || preferences.generation !== serial) return
            preferences.request = preferences.read(preferences.preferenceUrl, function(actual) {
                if (!preferences.saving || preferences.generation !== serial) return
                timeout.stop()
                preferences.saving = false
                if (actual === body) preferences.cassetteEnabled = value
                else preferences.error = "Could not save cassette setting. Try again."
            })
        }
        xhr.open("PUT", preferenceUrl)
        xhr.send(body + "\n")
    }
    Timer {
        id: timeout
        interval: 3000
        onTriggered: {
            preferences.saving = false
            preferences.ready = true
            preferences.generation++
            if (preferences.request) preferences.request.abort()
            preferences.error = "Cassette setting timed out. Choose On or Off to retry."
        }
    }

    // The tape and reels for a format ("mp3_128" … "dsd", Tapes.FORMATS): { tape, reel }
    function skinFor(format) {
        var s = skins[format]
        return s ? s : Tapes.defaults()[Tapes.format(format).key]
    }
    function applySkins(text) {
        skins = Tapes.parse(text)
        skinsVersion++
    }
    // (a missing file never answers here, Qt 5.3: Wampy's choices stay)
    function loadSkins() {
        var serial = ++skinsGeneration
        read(skinsUrl, function(text) {
            if (preferences.skinsGeneration === serial && !preferences.skinsSaving) preferences.applySkins(text)
        })
    }
    function saveSkins(next) {
        var body = Tapes.write(next)
        var serial = ++skinsGeneration
        skins = Tapes.parse(body)   // shown at once; read back below
        skinsVersion++
        skinsSaving = true
        error = ""
        skinsTimeout.restart()
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || preferences.skinsGeneration !== serial) return
            preferences.read(preferences.skinsUrl, function(actual) {
                if (preferences.skinsGeneration !== serial) return
                skinsTimeout.stop()
                preferences.skinsSaving = false
                if (actual + "\n" !== body) preferences.error = "Could not save the tapes. Try again."
                preferences.applySkins(actual)
            })
        }
        xhr.open("PUT", skinsUrl)
        xhr.send(body)
    }
    function setSkin(format, tapeKey, reelKey) {
        var next = {}
        for (var k in skins) next[k] = { tape: skins[k].tape, reel: skins[k].reel }
        next[format] = { tape: tapeKey, reel: reelKey }
        saveSkins(next)
    }
    function resetSkins() { saveSkins(Tapes.defaults()) }
    Timer {
        id: skinsTimeout
        interval: 3000
        onTriggered: {
            preferences.skinsGeneration++
            preferences.skinsSaving = false
            preferences.error = "Could not save the tapes. Try again."
        }
    }
    Component.onCompleted: load()
}
