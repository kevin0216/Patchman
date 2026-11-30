import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/topbar"

// Host test for the ZX300 battery percentage filter (BatteryState.nextPercent).
// Times are in ms; readings normally arrive every 10 s while the screen is on.
// r41: and the indicator's charging sweep.
Item {
    BatteryState {
        id: battery
        smoothUrl: ""
    }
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
        function init() { st = {}; t = 0; battery.smoothSaved = null }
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
        function test_long_screen_off_catches_up_at_once() {
            feed([80, 80, 80], "Discharging")
            compare(feed([70], "Discharging", 3600000), 70)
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
        function test_unplug_from_full_steps_down() {
            feed([100], "Full")
            compare(feed([95], "Discharging"), 100)
            var shown = 100
            for (var i = 0; i < 12; i++) shown = feed([95], "Discharging")
            verify(shown >= 97 && shown < 100, "1% a minute after unplugging: " + shown)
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
}
