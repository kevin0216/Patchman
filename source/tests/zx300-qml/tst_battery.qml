import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/topbar"
import "../../targets/nw-zx300/ui/topbar/BatteryHistory.js" as BatteryHistory

// Host test for the ZX300 battery percentage filter (BatteryState.nextPercent).
// Times are in ms; readings normally arrive every 10 s while the screen is on.
// r41: and the indicator's charging sweep, and the percentage that calibrates itself
// (BatteryHistory.js): simulated sessions drive the minute samples and 10 s readings directly with
// simulated times (no timers), against a true charge with a sag per load and noise.
Item {
    // (no file is read or written: no saved value, learning file, debug flag, diagnostic or history)
    BatteryState {
        id: battery
        smoothUrl: ""
        learnUrl: ""
        debugFlagUrls: []
        diagnosticUrl: ""
        learning: false
    }
    // two status bars: the first to sample learns; both show the shared value
    BatteryState { id: owner; smoothUrl: ""; learnUrl: ""; debugFlagUrls: []; diagnosticUrl: ""; learning: false; historyDir: "" }
    BatteryState { id: viewer; smoothUrl: ""; learnUrl: ""; debugFlagUrls: []; diagnosticUrl: ""; learning: false; historyDir: "" }
    QtObject {
        id: chargingModel
        property bool available: true
        property int percent: 50
        property bool full: false
        property bool charging: true
        property bool screenOn: true
        function acquire() { }
        function release() { }
    }
    BatteryIndicator { id: indicator; batteryModel: chargingModel; compactMode: true }

    // r41: while charging the fill sweeps in eighths every 300 ms (a Timer: no animation running at
    // the display rate), back to empty after full; it stops, empty, when charging stops
    TestCase {
        name: "BatterySweep"
        function test_sweep_steps() {
            verify(indicator.animating)
            var seen = []
            var note = function () { seen.push(indicator.sweep) }
            indicator.sweepChanged.connect(note)
            wait(3000)
            indicator.sweepChanged.disconnect(note)
            verify(seen.length >= 9 && seen.length <= 11, "steps " + seen.length)
            var wrapped = false
            for (var i = 0; i < seen.length; i++) {
                compare(seen[i] * 8, Math.round(seen[i] * 8))
                if (i === 0) continue
                if (seen[i] === 0) { compare(seen[i - 1], 1); wrapped = true }
                else compare(seen[i] - seen[i - 1], 0.125)
            }
            verify(wrapped)
            chargingModel.charging = false
            verify(!indicator.animating)
            compare(indicator.sweep, 0)
            seen = []
            indicator.sweepChanged.connect(note)
            wait(700)
            indicator.sweepChanged.disconnect(note)
            compare(seen.length, 0)
            compare(indicator.fillFraction, 0.5)
        }
    }

    TestCase {
        name: "BatteryFilter"
        property var st: ({})
        property int t: 0
        function init() { st = {}; t = 0; battery.smoothSaved = null; BatteryHistory.reset() }
        // Feed readings 10 s apart; return the last shown value.
        function feed(values, status, gap) {
            var shown = -1
            for (var i = 0; i < values.length; i++) {
                t += gap === undefined ? 10000 : gap
                shown = battery.nextPercent(st, values[i], status, t)
            }
            return shown
        }

        function test_first_reading_is_shown() {
            compare(feed([60], "Discharging"), 60)
        }
        function test_brief_sag_is_ignored() {
            feed([60, 60, 60], "Discharging")
            compare(feed([54], "Discharging"), 60)
            compare(feed([60, 60], "Discharging"), 60)
        }
        function test_never_rises_on_battery() {
            feed([60, 60, 60], "Discharging")
            compare(feed([63, 64, 63], "Discharging"), 60)
        }
        function test_falls_at_most_one_percent_a_minute() {
            feed([60, 60, 60], "Discharging")
            var seen = []
            for (var i = 0; i < 24; i++) seen.push(feed([52], "Discharging"))
            compare(seen[0], 60)                   // one low reading: median still 60
            compare(seen[5], 60)
            compare(seen[6], 59)                   // one minute after the median fell
            compare(seen[12], 58)
            compare(seen[23], 57)                  // under four minutes
            for (i = 0; i < 60; i++) feed([52], "Discharging")
            compare(feed([52], "Discharging"), 52)  // and stops at the reading
        }
        // r41: after a gap the first reading is held until a second agrees (one dip at wake-up, the
        // screen just turned on, no longer sets the value for good); then it catches up at once.
        function test_long_screen_off_catches_up_at_once() {
            feed([80, 80, 80], "Discharging")
            compare(feed([70], "Discharging", 3600000), 80)
            compare(feed([70], "Discharging"), 70)
        }
        function test_one_dip_after_a_gap_is_not_followed() {
            feed([80, 80, 80], "Discharging")
            compare(feed([72], "Discharging", 3600000), 80)
            compare(feed([79], "Discharging"), 79)   // median of 72 and 79: the higher
        }
        function test_low_battery_follows_immediately() {
            feed([12, 12, 12], "Discharging")
            compare(feed([9, 9], "Discharging"), 9)
        }
        function test_no_jump_when_plugged_in() {
            feed([59, 59, 59], "Discharging")
            compare(feed([72], "Charging"), 59)    // voltage jumps with the charger
            compare(feed([72, 72], "Charging"), 59)
        }
        function test_charging_rescaled_to_meet_100() {
            feed([59, 59, 59], "Discharging")
            feed([72], "Charging")
            // Raw halfway from 72 to 100 -> shown halfway from 59 to 100 (80),
            // reached at 1% per 30 s.
            var shown = feed([86, 86, 86], "Charging")
            verify(shown > 59 && shown < 80, "rising gradually: " + shown)
            for (var i = 0; i < 80; i++) shown = feed([86], "Charging")
            compare(shown, 80)
            for (i = 0; i < 80; i++) shown = feed([100], "Charging")
            compare(shown, 99)                     // 100 only at Full
            compare(feed([100], "Full"), 100)
        }
        function test_never_falls_on_the_charger() {
            feed([59, 59, 59], "Discharging")
            feed([72, 80, 80, 80], "Charging")
            for (var i = 0; i < 20; i++) feed([80], "Charging")
            var shown = feed([80], "Charging")
            compare(feed([70, 70, 70], "Charging"), shown)
        }
        // r41: r3 fell 1% a minute after unplugging, following the voltage as it relaxed after the
        // charge. For 30 minutes after unplugging it now falls at most 0.1 point a minute (or the
        // learned rate), then as before.
        function test_unplug_from_full_steps_down() {
            feed([100], "Full")
            compare(feed([95], "Discharging"), 100)
            var shown = 100
            for (var i = 0; i < 12; i++) shown = feed([95], "Discharging")
            compare(shown, 100)                    // 2 minutes: 99.8
            for (i = 0; i < 6 * 28; i++) shown = feed([95], "Discharging")
            compare(shown, 97)                     // 30 minutes: 97
            for (i = 0; i < 6 * 3; i++) shown = feed([95], "Discharging")
            compare(shown, 95)                     // then 1% a minute to the reading
        }
        function test_unplug_after_rescale_keeps_value() {
            feed([59, 59, 59], "Discharging")
            feed([72], "Charging")
            for (var i = 0; i < 80; i++) feed([86], "Charging")
            var charged = feed([86], "Charging")
            compare(feed([82, 82, 82], "Discharging"), charged)   // relaxed raw above shown: no rise
        }
        function test_recalibrates_upward_only_after_ten_minutes() {
            feed([40, 40, 40], "Discharging")
            compare(feed([52, 52, 52], "Discharging"), 40)
            for (var i = 0; i < 60; i++) feed([52], "Discharging")
            compare(feed([52], "Discharging"), 52)
        }
        function test_restores_recent_saved_value() {
            battery.smoothSaved = {version: 1, t: 5000, shown: 55, mode: "dis"}
            compare(feed([60], "Discharging"), 55)
        }
        function test_restored_discharge_value_is_plug_in_baseline() {
            battery.smoothSaved = {version: 1, t: 5000, shown: 55, mode: "dis"}
            compare(feed([75], "Charging"), 55)
        }
        function test_ignores_old_saved_value() {
            battery.smoothSaved = {version: 1, t: 0, shown: 55, mode: "dis"}
            t = 700000
            compare(feed([60], "Discharging"), 60)
        }
        function test_first_reading_on_charger() {
            compare(feed([100], "Charging"), 99)
            st = {}
            compare(feed([70], "Charging"), 70)
        }
    }
    // r41: the percentage that calibrates itself. A simulated Walkman: a true charge S that falls with
    // the load (%/min: 0.03 awake, +0.025 playing, +0.12 screen, +0.035 DSEE Ultimate, +0.10 network
    // player), a kernel capacity that reads S less a sag per load (screen 3, DSEE Ultimate 2, network
    // player 4) plus noise, rounded; on the charger S + 14 (less above 80) and 100 at Full; after
    // unplugging 3 more, relaxing over 15 minutes. "owner" takes the minute samples, "viewer" the
    // 10 s readings while the screen is on, as two status bars would.
    TestCase {
        name: "BatteryLearning"
        when: windowShown          // after every BatteryState has completed (and subscribed)
        property var w: null
        // a usage cycle (64 min): [minutes, screen, DSEE, network player]; every change is one load
        property var cycle: [[25, 0, "u", 0], [4, 1, "u", 0], [3, 1, "-", 0], [3, 1, "-", 1],
                             [20, 0, "-", 1], [3, 1, "-", 1], [3, 1, "-", 0], [3, 1, "u", 0]]
        function init() {
            BatteryHistory.reset()
            BatteryHistory.learned.loaded = true
            BatteryHistory.io.debug = 0
            // simulated time starts at this hour (a bar shown later compares with the clock), so the
            // samples fall at whole minutes and every run is the same
            var hour = Math.floor(Date.now() / 3600000) * 3600000
            w = {seed: 12345, S: 100, t: hour, start: hour, scr: 0, dsee: "u", net: 0, usb: 0, status: "Discharging",
                 relaxAt: -1e12, readings: [], errors: []}
        }
        function rnd() { w.seed = (w.seed * 16807) % 2147483647; return w.seed / 2147483647 }
        function noise() { return (rnd() + rnd() + rnd() - 1.5) * 1.2 }
        function sag() { return (w.scr ? 3 : 0) + (w.dsee === "u" ? 2 : 0) + (w.net ? 4 : 0) }
        function drain() {
            return 0.03 + (w.dsee === "u" || w.net ? 0.025 : 0) + (w.scr ? 0.12 : 0) + (w.dsee === "u" ? 0.035 : 0) + (w.net ? 0.10 : 0)
        }
        function raw() {
            var v
            if (w.status === "Full") v = 100
            else if (w.status === "Charging") v = w.S + 14 * (1 - Math.max(0, w.S - 80) / 40) + noise() * 0.5
            else {
                v = w.S - sag() + noise()
                var since = (w.t - w.relaxAt) / 60000
                if (since >= 0 && since < 60) v += 3 * Math.exp(-since / 15)
            }
            return Math.max(0, Math.min(100, Math.round(v)))
        }
        function texts(r) {
            return {cap: String(r), st: w.status, usb: w.usb ? "1" : "0", ac: "", br: w.scr ? "120" : "0",
                    dsee: w.dsee === "u" ? "ultimate" : "", net: w.net ? '{"st":"playing","owner":"net"}' : '{"st":"stopped","owner":"sony"}',
                    app: "keys sony suspended 0 sony 0 sleep sony func 2"}
        }
        // Advance, 10 s at a time: the owner's sample every minute, the viewer's reading in between
        // while the screen is on; after each reading, both bars show the same value; check(r) if given.
        function run(minutes, check) {
            for (var i = 0; i < minutes * 6; i++) {
                w.t += 10000
                if (w.status === "Charging") {
                    w.S = Math.min(100, w.S + (w.S < 80 ? 0.9 : 0.9 * Math.max(0.15, (100 - w.S) / 20)) / 6)
                    if (w.S >= 99.95) { w.S = 100; w.status = "Full" }
                } else if (w.status !== "Full") {
                    w.S = Math.max(0, w.S - drain() / 6)
                }
                var r = raw()
                if (Math.round(w.t / 10000) % 6 === 0) {
                    verify(owner.takeSample(texts(r), w.t))
                } else if (w.scr) {
                    viewer.screenOn = true
                    viewer.applyReading(String(r), w.status, "", w.usb ? "1" : "0", w.t)
                } else continue
                if (owner.percent !== viewer.percent) fail("bars differ: " + owner.percent + " " + viewer.percent)
                w.readings.push(r)
                if (check) check(r, owner.percent)
            }
        }
        function runCycles(n, check) {
            for (var k = 0; k < n; k++)
                for (var j = 0; j < cycle.length; j++) {
                    w.scr = cycle[j][1]; w.dsee = cycle[j][2]; w.net = cycle[j][3]
                    run(cycle[j][0], check)
                }
        }
        // monotonic on battery; error against the true charge after `after` (ms of simulated time)
        function watcher(after) {
            var last = -1, mode = ""
            return function (r, shown) {
                var m = w.status === "Discharging" ? "dis" : w.status
                if (m === mode && m === "dis" && shown > last) fail("rose on battery: " + last + " -> " + shown)
                if (m === mode && m === "Charging" && shown < last) fail("fell on the charger: " + last + " -> " + shown)
                last = shown
                mode = m
                if (m === "dis" && w.t >= after && w.S >= 20) w.errors.push(shown - w.S)
            }
        }
        function stats(errors) {
            var sum = 0, max = 0
            for (var i = 0; i < errors.length; i++) { sum += Math.abs(errors[i]); max = Math.max(max, Math.abs(errors[i])) }
            return {mean: sum / errors.length, max: max}
        }

        function test_class_from_the_files() {
            compare(BatteryHistory.keyOf(BatteryHistory.classOf({br: "0", dsee: "ultimate", usb: "0",
                net: '{"st":"playing","owner":"net"}', app: "keys net suspended 1 sony 3 sleep held func 7"})), "0u1b0")
            compare(BatteryHistory.keyOf(BatteryHistory.classOf({br: "128", dsee: "hx", usb: "1",
                net: '{"st": "loading"}', app: "keys sony suspended 0 sony 0 sleep sony func 1"})), "1h1d1")
            compare(BatteryHistory.keyOf(BatteryHistory.classOf({br: "", dsee: "", usb: "", net: "", app: ""})), "0-0-0")
        }

        // Sag per load converges from the jumps at load changes; drain rates per class are learned.
        function test_learned_sag_converges() {
            runCycles(9)                                  // 9.6 hours, 100% to 16%
            var L = BatteryHistory.learned
            console.log("learned: " + BatteryHistory.pack(L, 0))
            verify(L.sag.scr.n >= 30 && Math.abs(L.sag.scr.v - 3) < 0.5, "screen sag " + L.sag.scr.v)
            verify(L.sag.ult.n >= 15 && Math.abs(L.sag.ult.v - 2) < 0.5, "DSEE Ultimate sag " + L.sag.ult.v)
            verify(L.sag.net.n >= 15 && Math.abs(L.sag.net.v - 4) < 0.5, "network player sag " + L.sag.net.v)
            verify(Math.abs(L.rate["0u0-0"].v - 0.09) < 0.025, "screen off, DSEE Ultimate: " + L.rate["0u0-0"].v)
            verify(Math.abs(L.rate["0-1-0"].v - 0.155) < 0.035, "screen off, network player: " + L.rate["0-1-0"].v)
        }

        // Monotonic on battery, the same in both bars, and within a few points of the true charge
        // once learned (about 4 hours); r3's filter alone (nothing learned) for comparison.
        function test_shown_follows_true_charge() {
            var cycles = 9
            runCycles(cycles, watcher(w.start + 4 * 64 * 60000))
            var learned = stats(w.errors)
            init()
            BatteryHistory.learned.loaded = false        // r3's filter: nothing is learned
            runCycles(cycles, watcher(w.start + 4 * 64 * 60000))
            var r3 = stats(w.errors)
            console.log("error after 4 h, learned: mean " + learned.mean.toFixed(2) + " max " + learned.max.toFixed(2)
                        + "; r3: mean " + r3.mean.toFixed(2) + " max " + r3.max.toFixed(2))
            verify(learned.max <= 3, "learned max error " + learned.max)
            verify(learned.mean <= 1, "learned mean error " + learned.mean)
            verify(r3.mean >= learned.mean + 2, "r3 mean error " + r3.mean)
        }

        // Near empty: never above raw + 8, and at raw 10 or less, raw.
        function test_never_above_raw_near_empty() {
            runCycles(6)
            w.S = 25
            var low = 0
            var check = function (r, shown) {
                var n = w.readings.length, m = n >= 3 ? [w.readings[n - 1], w.readings[n - 2], w.readings[n - 3]].sort(function (a, b) { return a - b })[1] : r
                if (shown > m + 8) fail("shown " + shown + " over raw " + m + " + 8")
                if (m <= 10 && shown > m) fail("shown " + shown + " over raw " + m + " at 10 or less")
                if (m <= 10) low++
            }
            w.scr = 1; w.dsee = "-"; w.net = 1                    // the heaviest load, screen on all along
            run(400, check)
            verify(low > 100, "reached 10%: " + low)
            compare(owner.percent, Math.min(w.readings[w.readings.length - 1], owner.percent))
        }

        // Charging: never down, 99 at most until Full, 100 at Full; the finishing time learned from the
        // first charge makes the second closer; unplugging keeps the value while the voltage relaxes.
        function test_charge_to_full_and_unplug() {
            runCycles(6)
            var charges = []
            for (var k = 0; k < 2; k++) {
                w.scr = 0; w.dsee = "u"; w.net = 0
                w.usb = 1; w.status = "Charging"
                var errs = []
                run(240, function (r, shown) {
                    if (w.status === "Charging") {
                        if (shown > 99) fail("100 before Full")
                        if (w.S >= 20) errs.push(shown - w.S)
                    } else compare(shown, 100, "Full is 100")
                })
                compare(w.status, "Full")
                compare(owner.percent, 100)
                charges.push(stats(errs))
                // unplug: the value stays while the voltage relaxes
                w.usb = 0; w.status = "Discharging"; w.relaxAt = w.t; w.scr = 1
                run(3)
                w.scr = 0
                var lowest = 100
                run(30, function (r, shown) { lowest = Math.min(lowest, shown - w.S) })
                verify(lowest >= -1.5, "below the true charge after unplugging: " + lowest)
                verify(owner.percent >= 96, "30 minutes after unplugging: " + owner.percent)
                runCycles(6, watcher(0))
            }
            var finish = BatteryHistory.learned.chg.usb
            console.log("charging error, first " + charges[0].mean.toFixed(2) + "/" + charges[0].max.toFixed(1)
                        + ", second " + charges[1].mean.toFixed(2) + "/" + charges[1].max.toFixed(1)
                        + "; finishing time " + finish.v.toFixed(1) + " min")
            verify(finish.n >= 1)
            verify(charges[1].mean < charges[0].mean, "the learned charge is closer")
            verify(charges[1].max <= 7, "second charge max error " + charges[1].max)   // the finishing phase is drawn straight
        }

        // Learning persists across a restart (the same files the player writes), and so does the
        // shown value within 10 minutes.
        function test_learning_persists_across_restart() {
            runCycles(6)
            var L = BatteryHistory.learned
            verify(BatteryHistory.saveDue(w.t), "a save is due")
            var text = BatteryHistory.pack(L, w.t)
            verify(text.length < 1024, "small: " + text.length)
            var shownText = BatteryHistory.packShown(w.t)
            var before = owner.percent
            // the player restarts: a new engine reads both files
            BatteryHistory.reset()
            verify(BatteryHistory.unpack(BatteryHistory.learned, text))
            BatteryHistory.learned.loaded = true
            BatteryHistory.io.saved = JSON.parse(shownText)
            compare(BatteryHistory.pack(BatteryHistory.learned, 0), BatteryHistory.pack(JSON.parse(JSON.stringify(L)), 0))
            w.t += 120000
            w.scr = 1; w.dsee = "-"; w.net = 1                     // a heavy load at once: compensated
            var trueNow = w.S
            run(2)
            verify(Math.abs(owner.percent - before) <= 1, "restored: " + before + " -> " + owner.percent)
            verify(Math.abs(owner.percent - trueNow) <= 2, "compensated: " + owner.percent + " true " + trueNow)
            // without the learning, the same moment shows the sagged raw
            BatteryHistory.reset()
            BatteryHistory.learned.loaded = true
            var st = {}
            var r0 = Math.round(trueNow - 7)
            compare(battery.nextPercent(st, r0, "Discharging", 0, BatteryHistory.classOf(texts(r0))), r0)
        }

        // One learner: the first bar to sample. The other's samples are refused and teach nothing; its
        // 10 s readings move the shared value, which both show; a bar shown later starts from it.
        function test_one_learner_two_bars() {
            runCycles(1)
            var L = BatteryHistory.learned
            var counts = BatteryHistory.pack(L, 0)
            verify(!viewer.takeSample(texts(raw()), w.t + 30000), "the viewer does not sample")
            compare(BatteryHistory.pack(L, 0), counts)
            viewer.screenOn = true
            w.t += 40000
            viewer.applyReading(String(raw()), "Discharging", "", "0", w.t)
            compare(BatteryHistory.pack(L, 0), counts, "a 10 s reading teaches nothing")
            compare(owner.percent, viewer.percent)
            var late = Qt.createQmlObject('import "../../targets/nw-zx300/ui/topbar"; BatteryState { smoothUrl: ""; learnUrl: ""; debugFlagUrls: []; diagnosticUrl: ""; learning: false; capacityUrl: ""; statusUrl: ""; voltageUrl: ""; usbOnlineUrl: ""; brightnessUrl: "" }',
                                          battery.parent, "late")
            compare(late.percent, -1)
            late.acquire()
            compare(late.percent, owner.percent, "a bar shown later starts from the shared value")
            late.release()
            late.destroy()
            // the owner gone, another bar takes the learning over
            BatteryHistory.release(owner)
            w.t += 60000
            verify(viewer.takeSample(texts(raw()), w.t))
            verify(!owner.takeSample(texts(raw()), w.t + 1000))
            compare(owner.percent, viewer.percent)
        }

        // Little logging: no history or diagnostic file unless debugging.
        function test_history_only_when_debugging() {
            run(5)
            compare(owner.historyWriter, null)
            compare(owner.historyHour, "")
            var events = battery.history.length
            battery.record("test")
            compare(battery.history.length, events, "no diagnostic events")
            BatteryHistory.io.debug = 1
            var line = owner.historyLine(w.t, texts(57), BatteryHistory.classOf(texts(57)))
            compare(line.split(",").length, owner.historyHeader.split(",").length)
            verify(/,57,,Discharging,0,0,\d+,U,stopped,sony,2,\d+\.\d,0u0-0,\d\.\d$/.test(line.slice(16)), line)
            compare(owner.historyWriter, null, "no file with no folder")
            battery.record("test")
            compare(battery.history.length, events + 1)
            BatteryHistory.io.debug = 0
        }

        // r49: the app hook's "gc N" at the end of its state line (asked 20 s into each screen-off):
        // one JavaScript collection for each new N, none without one; the sample takes it
        function test_collects_once_per_gc_number() {
            battery.gcSeen = ""
            battery.collectIfAsked("keys sony suspended 0 sony 0 sleep sony func 2\n")
            compare(battery.gcSeen, "", "no number: no collection")
            battery.collectIfAsked("keys sony suspended 0 sony 0 sleep sony func 2 gc 1\n")
            compare(battery.gcSeen, "1")
            battery.collectIfAsked("keys sony suspended 0 sony 0 sleep sony func 2 gc 1\n")
            compare(battery.gcSeen, "1", "the same number again: nothing")
            battery.collectIfAsked("keys net suspended 1 sony 3 sleep held func -1 gc 12\n")
            compare(battery.gcSeen, "12")
            battery.collectIfAsked("")
            compare(battery.gcSeen, "12", "an unreadable state changes nothing")
            var learner = BatteryHistory.claim(owner) ? owner : viewer
            var t = texts(raw())
            t.app = "keys sony suspended 0 sony 0 sleep sony func 2 gc 13"
            w.t += 60000
            verify(learner.takeSample(t, w.t))
            compare(learner.gcSeen, "13", "the minute sample collects")
        }
    }
}
