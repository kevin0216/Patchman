.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port r40: the USB DAC screen's text (ui/usbdac/UsbDacPage.qml), shown for 4 s under
// "USB DAC" when the Direct switch changes: which way the sound now goes. Sony's line there takes
// about 400 px of 22 px text.

var SONY = "Sony's sound processing"
var DIRECT = "Direct: low latency"

var T = {}
T[SONY] = ["Sony 音效處理", "ソニーの音質処理"]
T[DIRECT] = ["Direct：低延遲", "Direct：低遅延"]

function sony() { return Tr.pick(T, SONY) }
function direct() { return Tr.pick(T, DIRECT) }

// r41: Settings > Function Settings > USB DAC Settings > Direct Mode (UsbDacSettingRow.qml), the
// same setting as the screen's Direct switch. Sony's row description does not wrap (width 376,
// 22 px text), so the text carries its line breaks (measured with the player's fonts: at most
// 356, 338 and 363 px in English, Chinese and Japanese).
var MODE = "Direct Mode"
var MODE_ROW = "Low latency: the computer's audio\ngoes straight to the DAC, without\nSony's sound processing. Off: DSEE,\nEQ and the other effects apply."
var MODE_OFF = "Not available: Sony's own USB DAC\nis in use."
T[MODE] = ["Direct 模式", "Directモード"]
T[MODE_ROW] = ["低延遲：電腦音訊直接送至 DAC，\n不經 Sony 音效處理。關閉時套用\nDSEE、等化器等音效。",
               "低遅延：パソコンの音声をDACへ\n直接送ります（ソニーの音質処理\nなし）。オフ：DSEE、イコライザー\nなどの音質処理が有効になります。"]
T[MODE_OFF] = ["無法使用：目前使用 Sony 原廠\nUSB DAC。", "使用できません：ソニー本来の\nUSB DACを使用中です。"]

function mode() { return Tr.pick(T, MODE) }
function modeRow(available) { return Tr.pick(T, available ? MODE_ROW : MODE_OFF) }

// Sony's own format line, as its USB DAC service writes it ("PCM 44.1 kHz", "PCM 96 kHz").
function format(rate) {
    var k = rate / 1000
    return "PCM " + (rate % 1000 ? k.toFixed(1) : String(k)) + " kHz"
}

// Sony's DAC level meter (PeakMeter, 31 segments, 13 px each, from x 39): its scale labels sit
// at segment 0.2 (-inf), 5.5 (-40), 10.5 (-30), 15.5 (-20), 20.5 (-10), 25.5 (-5) and 30.5 (0).
// Returns how many segments are lit for a level in dBFS (-60 stands for -inf).
var MARKS = [[-60, 0], [-40, 5.46], [-30, 10.46], [-20, 15.46], [-10, 20.46], [-5, 25.46], [0, 30.46]]
function segments(db) {
    if (db <= MARKS[0][0]) return 0
    if (db >= 0) return 31
    for (var i = 1; i < MARKS.length; i++) {
        if (db <= MARKS[i][0]) {
            var a = MARKS[i - 1], b = MARKS[i]
            return Math.max(0, Math.min(31, Math.round(a[1] + (b[1] - a[1]) * (db - a[0]) / (b[0] - a[0]))))
        }
    }
    return 31
}

// |sample| on a 32-bit scale to dBFS (-100 for silence)
function dbfs(peak) {
    return peak > 0 ? 20 * Math.log(peak / 2147483647) / Math.LN10 : -100
}
