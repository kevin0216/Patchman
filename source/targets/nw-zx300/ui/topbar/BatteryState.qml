import QtQuick 2.3
import "BatteryHistory.js" as BatteryHistory

Item {
    id: battery
    // Shared by the native status icons; no daemon, audio hook or charger writes.
    property string capacityUrl: "file:///sys/class/power_supply/battery/capacity"
    property string statusUrl: "file:///sys/class/power_supply/battery/status"
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property string voltageUrl: "file:///sys/class/power_supply/battery/voltage_now"
    property string usbOnlineUrl: "file:///sys/class/power_supply/usb/online"
    property string acOnlineUrl: "file:///sys/class/power_supply/ac/online"
    property string diagnosticUrl: "file:///data/sony-peq/runtime/battery-diagnostic.json"
    property string rawCapacity: ""
    property string rawStatus: ""
    property string rawBrightness: ""
    property string rawVoltage: ""
    property string rawUsbOnline: ""
    property string nativeIcon: ""
    property double startedAt: Date.now()
    property var history: []
    property int diagnosticWrites: 0
    property bool diagnosticWriting: false
    property var diagnosticRequest: null
    property int consumers: 0
    property bool available: false
    property int percent: -1
    property string chargeStatus: ""
    property bool screenOn: false
    readonly property bool charging: available && chargeStatus === "Charging"
    readonly property bool full: available && chargeStatus === "Full"
    property bool reading: false
    property bool brightnessPending: false
    property int generation: 0
    property var requests: []
    property int brightnessGeneration: 0
    property var brightnessRequest: null
    readonly property bool refreshRunning: refresh.running
    readonly property bool displayPollRunning: displayPoll.running

    // NW-ZX300 port: the kernel capacity follows battery voltage, so it sags under load, jumps up
    // when a charger raises the voltage and falls back after unplugging. r3 filtered it (median of 3,
    // never up on battery or down on the charger, gradual steps, 100 only at Full). r41: the
    // percentage calibrates itself with normal use (BatteryHistory.js): it learns each load's sag
    // (screen, DSEE, the network player, USB DAC, Bluetooth receiver) from the jump when the load
    // changes, each load class's drain rate and the charger's finishing time, and shows one state of
    // charge, shared by every status bar. Until a class is learned it behaves as r3's filter.
    // Raw values stay in the diagnostic log (debug only).
    property int rawPercent: -1
    property string smoothUrl: "file:///data/sony-peq/runtime/battery-shown.json"
    property var smoothSaved: null
    property string learnUrl: "file:///data/sony-peq/runtime/battery-learn.json"
    property var debugFlagUrls: ["file:///contents/Nextman-debug", "file:///contents/Patchman-debug"]
    // r3's filter step on a state object of the caller's (tests), with the learned parameters
    function nextPercent(st, raw, status, now, cls) {
        return BatteryHistory.step(st, BatteryHistory.learned, raw, status, now, cls || null,
                                   smoothSaved || BatteryHistory.io.saved)
    }
    // the shared value, from any BatteryState's reading: every status bar shows it at once
    function adopt(shown, status, raw) {
        rawPercent = raw
        chargeStatus = status
        percent = shown
        available = true
    }
    function share(raw, status, now, cls, sampled) {
        var shown = BatteryHistory.observe(battery, raw, status, now, cls, sampled)
        BatteryHistory.publish(shown, status, raw)
        saveSmooth(now)
        return shown
    }
    function saveSmooth(now) {
        var st = BatteryHistory.state, io = BatteryHistory.io
        if (!smoothUrl.length || !(st.soc >= 0)) return
        var key = BatteryHistory.shown() + "/" + st.mode + "/" + st.base
        if (key === io.written) return
        io.written = key
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", smoothUrl)
        xhr.send(BatteryHistory.packShown(now) + "\n")
    }
    function saveLearned(now) {
        var L = BatteryHistory.learned
        if (!learnUrl.length || !BatteryHistory.saveDue(now)) return
        L.dirty = false
        L.urgent = false
        L.savedAt = now
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", learnUrl)
        xhr.send(BatteryHistory.pack(L, now) + "\n")
    }
    // The first BatteryState reads the saved value, the learned parameters and the debug flag.
    function loadShared() {
        var io = BatteryHistory.io
        if (!io.loading.shown) {
            io.loading.shown = true
            if (smoothUrl.length) readText(smoothUrl, function (value) {
                try {
                    var saved = JSON.parse(value)
                    if (saved && (saved.version === 1 || saved.version === 2) && typeof saved.t === "number")
                        BatteryHistory.io.saved = saved
                } catch (error) {
                }
            })
        }
        if (!io.loading.learn) {
            io.loading.learn = true
            if (!learnUrl.length) BatteryHistory.learned.loaded = true
            else readText(learnUrl, function (value) {
                BatteryHistory.unpack(BatteryHistory.learned, value)
                BatteryHistory.learned.loaded = true
            })
        }
        if (!io.loading.debug) {
            io.loading.debug = true
            var left = debugFlagUrls.length, found = false
            if (!left) io.debug = 0
            debugFlagUrls.forEach(function (url) {
                var x = new XMLHttpRequest(), opened = false
                x.onreadystatechange = function () {
                    if (x.readyState === XMLHttpRequest.HEADERS_RECEIVED) opened = true   // (a missing file skips it)
                    if (x.readyState !== XMLHttpRequest.DONE) return
                    if (opened || x.responseText.length > 0) found = true
                    if (--left === 0) BatteryHistory.io.debug = found ? 1 : 0
                }
                x.open("GET", url)
                x.send()
            })
        }
    }

    function noteNativeIcon(name) {
        if (nativeIcon === name) return
        nativeIcon = String(name).slice(0, 120)
        record("native-icon")
    }
    function record(reason) {
        // r41: only while debugging (little logging otherwise)
        if (BatteryHistory.io.debug !== 1 || diagnosticWrites >= 120) return
        var rows = history.slice(0)
        rows.push({ms:Math.round(Date.now()-startedAt),reason:reason,
                   capacityRaw:rawCapacity,statusRaw:rawStatus,
                   brightnessRaw:rawBrightness,voltageRaw:rawVoltage,usbOnlineRaw:rawUsbOnline,
                   nativeIcon:nativeIcon,percent:percent,rawPercent:rawPercent,available:available,
                   charging:charging,full:full,screenOn:screenOn,consumers:consumers})
        while (rows.length > 64) rows.shift()
        history = rows
        if (!diagnosticFlush.running) diagnosticFlush.start()
    }
    function writeDiagnostic() {
        if (!diagnosticUrl.length || diagnosticWriting || diagnosticWrites >= 120) return
        var body = JSON.stringify({version:1,build:"topbar-balanced-3",events:history})
        while (body.length > 32768 && history.length > 1) {
            history = history.slice(1)
            body = JSON.stringify({version:1,build:"topbar-balanced-3",events:history})
        }
        if (body.length > 32768) return
        diagnosticWrites++
        diagnosticWriting = true
        var xhr = new XMLHttpRequest()
        diagnosticRequest = xhr
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            diagnosticDeadline.stop()
            diagnosticWriting = false
            diagnosticRequest = null
        }
        diagnosticDeadline.start()
        xhr.open("PUT", diagnosticUrl)
        xhr.send(body + "\n")
    }
    Timer { id: diagnosticFlush; interval: 2000; onTriggered: battery.writeDiagnostic() }
    Timer {
        id: diagnosticDeadline
        interval: 2000
        onTriggered: {
            if (battery.diagnosticRequest) battery.diagnosticRequest.abort()
            battery.diagnosticRequest = null
            battery.diagnosticWriting = false
        }
    }

    function acquire() {
        consumers++
        if (consumers !== 1) return
        // a status bar shown again: the shared value at once (no blank or old number), then a reading
        var st = BatteryHistory.state
        if (BatteryHistory.recent(Date.now())) adopt(BatteryHistory.shown(), st.status, st.window[st.window.length - 1])
        readBrightness()
        reload()
    }
    Component.onCompleted: { BatteryHistory.subscribe(battery); loadShared() }
    function release() {
        consumers = Math.max(0, consumers - 1)
        if (!consumers) { cancel(); screenOn = false }
        record("consumer-release")
    }
    function cancel() {
        generation++
        brightnessGeneration++
        deadline.stop()
        brightnessDeadline.stop()
        for (var i = 0; i < requests.length; i++) requests[i].abort()
        requests = []
        if (brightnessRequest) brightnessRequest.abort()
        brightnessRequest = null
        reading = false
        brightnessPending = false
    }
    function readText(url, done) {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                done(xhr.responseText.replace(/^\s+|\s+$/g, ""))
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
        return xhr
    }
    function reload() {
        if (!consumers || reading) return
        reading = true
        var serial = ++generation
        var left = 4
        var capacity = "", status = "", voltage = "", usb = ""
        requests = []
        deadline.start()
        function finish() {
            if (generation !== serial || --left) return
            deadline.stop()
            reading = false
            requests = []
            applyReading(capacity, status, voltage, usb, Date.now())
        }
        requests.push(readText(capacityUrl, function(value) {
            if (generation !== serial) return
            capacity = value; finish()
        }))
        requests.push(readText(statusUrl, function(value) {
            if (generation !== serial) return
            status = value; finish()
        }))
        requests.push(readText(voltageUrl, function(value) {
            if (generation !== serial) return
            voltage = value; finish()
        }))
        requests.push(readText(usbOnlineUrl, function(value) {
            if (generation !== serial) return
            usb = value; finish()
        }))
    }
    // A reading every 10 s while the screen is on: the shared value steps (its class: this screen
    // and USB, the rest from the learner's last sample); only the minute samples teach.
    function applyReading(capacity, status, voltage, usb, now) {
        var number = /^\d{1,3}$/.test(capacity) ? Number(capacity) : -1
        var known = ["Charging", "Discharging", "Not charging", "Full", "Unknown"].indexOf(status) >= 0
        rawCapacity = capacity.slice(0, 40)
        rawStatus = status.slice(0, 40)
        rawVoltage = voltage.slice(0, 40)
        rawUsbOnline = usb.slice(0, 40)
        if (number >= 0 && number <= 100 && known) {
            share(number, status, now, BatteryHistory.guessClass(screenOn, usb === "1"), false)
        } else {
            available = false
            rawPercent = -1
            percent = -1
            chargeStatus = ""
        }
        record("battery-read")
    }
    function readBrightness() {
        if (!consumers || brightnessPending) return
        brightnessPending = true
        var serial = ++brightnessGeneration
        brightnessDeadline.start()
        brightnessRequest = readText(brightnessUrl, function(value) {
            if (brightnessGeneration !== serial) return
            brightnessDeadline.stop()
            brightnessPending = false
            brightnessRequest = null
            var awake = /^\d+$/.test(value) && Number(value) > 0
            var waking = awake && !screenOn
            var changed = rawBrightness !== value
            rawBrightness = value.slice(0, 40)
            screenOn = awake
            if (changed) record("brightness-read")
            if (waking) reload()
        })
    }
    Timer {
        id: refresh
        interval: 10000
        repeat: true
        running: battery.consumers > 0 && battery.screenOn
        onTriggered: battery.reload()
    }
    // QQuickWindow can remain visible while Sony turns off the backlight.
    // One shared low-rate check stops the fill animation during screen-off.
    Timer {
        id: displayPoll
        interval: battery.charging ? (battery.screenOn ? 1000 : 1500) : (battery.screenOn ? 10000 : 5000)
        repeat: true
        running: battery.consumers > 0
        onTriggered: battery.readBrightness()
    }
    Timer {
        id: deadline
        interval: 3000
        onTriggered: {
            battery.generation++
            for (var i = 0; i < battery.requests.length; i++) battery.requests[i].abort()
            battery.requests = []
            battery.reading = false
            battery.available = false
            battery.percent = -1
            battery.chargeStatus = ""
        }
    }
    Timer {
        id: brightnessDeadline
        interval: 2500
        onTriggered: {
            battery.brightnessGeneration++
            if (battery.brightnessRequest) battery.brightnessRequest.abort()
            battery.brightnessRequest = null
            battery.brightnessPending = false
            battery.screenOn = false
        }
    }
    // ---- r41: the learner's sample, one a minute, screen on or off -----------------------------
    // Only the BatteryState that claims the learner (BatteryHistory.js) reads: the capacity and
    // status, USB and the ac supply, the backlight, DSEE (/tmp/pm-dsee-active), netplayd's state
    // (st) and the hook's function (func). All small sysfs and tmpfs files.
    // Debugging (/contents/Nextman-debug or Patchman-debug at start-up) it also writes one line a
    // minute to battery-history-HH.csv (a file per hour of the day, rewritten each minute: at most 60
    // lines, about 5 KB; an hour's file from the same date and hour, after a restart, is continued):
    // local time, capacity, voltage (mV), status, USB, screen, the shown percentage, DSEE (U, H, -),
    // netplayd's st and owner, func, then the state of charge, the class and the sag applied.
    // Otherwise no history is written. Nothing personal is recorded.
    property bool learning: true
    property int sampleInterval: 60000
    property string historyDir: "file:///data/sony-peq/runtime/"
    property string dseeUrl: "file:///tmp/pm-dsee-active"
    property string netStateUrl: "file:///tmp/patchman-net/state.json"
    property string appStateUrl: "file:///tmp/patchman-app/state"
    property var historyLines: []
    property string historyHour: ""
    property var historyWriter: null
    property int sampleSerial: 0
    readonly property string historyHeader: "time,capacity,mV,status,usb,screen,shown,dsee,net,owner,func,soc,class,sag"
    function historyUrl(hour) { return historyDir + "battery-history-" + hour + ".csv" }
    function sample() {
        if (!BatteryHistory.claim(battery)) return
        var serial = ++sampleSerial
        var urls = [["cap", capacityUrl], ["st", statusUrl], ["usb", usbOnlineUrl], ["ac", acOnlineUrl],
                    ["br", brightnessUrl], ["dsee", dseeUrl], ["net", netStateUrl], ["app", appStateUrl]]
        if (BatteryHistory.io.debug === 1) urls.push(["uv", voltageUrl])
        var v = {}, left = urls.length
        urls.forEach(function (u) {
            readText(u[1], function (text) {
                v[u[0]] = text
                if (--left === 0 && serial === battery.sampleSerial) battery.takeSample(v, Date.now())
            })
        })
    }
    // r49: the app hook's "gc N" (its "gc" command: 20 s into each screen-off, and for measuring):
    // the JavaScript heap is collected once for each new N, here on the app's own thread
    property string gcSeen: ""
    function collectIfAsked(app) {
        var g = /\bgc (\d+)/.exec(String(app))
        if (!g || g[1] === gcSeen) return
        gcSeen = g[1]
        var t = Date.now()
        gc()
        console.log("patchman: gc " + g[1] + ": the JavaScript heap collected in " + (Date.now() - t) + " ms")
    }
    // One sample (the files' text in v): the shared value steps and the learner learns.
    function takeSample(v, now) {
        if (!BatteryHistory.claim(battery)) return false
        collectIfAsked(v.app)
        var raw = /^\d{1,3}$/.test(v.cap) ? Number(v.cap) : -1
        var status = String(v.st)
        if (raw < 0 || raw > 100 || ["Charging", "Discharging", "Not charging", "Full", "Unknown"].indexOf(status) < 0)
            return false
        var c = BatteryHistory.classOf(v)
        share(raw, status, now, c, true)
        saveLearned(now)
        if (BatteryHistory.io.debug === 1) historyLine(now, v, c)
        return true
    }
    function historyLine(now, v, c) {
        var at = new Date(now)
        var hour = Qt.formatDateTime(at, "HH")
        var stamp = Qt.formatDateTime(at, "yyyy-MM-dd HH:mm")
        var mv = /^\d+$/.test(v.uv) ? String(Math.round(Number(v.uv) / 1000)) : ""
        var st = /"st"\s*:\s*"(\w*)"/.exec(String(v.net)), owner = /"owner"\s*:\s*"(\w*)"/.exec(String(v.net))
        var func = /\bfunc (-?\d+)/.exec(String(v.app))
        var soc = BatteryHistory.state.soc
        var line = [stamp, v.cap, mv, String(v.st).replace(/[^A-Za-z ]/g, ""), c.usb, c.scr, percent,
                    c.dsee === "u" ? "U" : c.dsee === "h" ? "H" : "-", st ? st[1] : "", owner ? owner[1] : "",
                    func ? func[1] : "", soc >= 0 ? soc.toFixed(1) : "", BatteryHistory.keyOf(c),
                    BatteryHistory.sagOf(BatteryHistory.learned, c).toFixed(1)].join(",")
        if (!historyDir.length) return line
        if (hour !== historyHour) {
            // a new hour: its file again from scratch, unless it is this date and hour's (a restart)
            historyHour = hour
            readText(historyUrl(hour), function (old) {
                var prefix = stamp.slice(0, 13)
                battery.historyLines = String(old).split("\n").filter(function (l) { return l.slice(0, 13) === prefix })
                battery.historyAppend(hour, line)
            })
            return line
        }
        historyAppend(hour, line)
        return line
    }
    function historyAppend(hour, line) {
        var rows = historyLines.slice(0)
        rows.push(line)
        while (rows.length > 61) rows.shift()
        historyLines = rows
        var xhr = new XMLHttpRequest()
        historyWriter = xhr
        xhr.open("PUT", historyUrl(hour))
        xhr.send(historyHeader + "\n" + rows.join("\n") + "\n")
    }
    Timer {
        id: sampler
        interval: battery.sampleInterval
        repeat: true
        running: battery.learning
        onTriggered: battery.sample()
    }
    Component.onDestruction: { BatteryHistory.release(battery); BatteryHistory.unsubscribe(battery); cancel() }
}
