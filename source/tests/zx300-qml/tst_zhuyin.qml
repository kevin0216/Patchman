import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/search/Zhuyin.js" as Zhuyin

// Host test for the search bar's Zhuyin keyboard (targets/nw-zx300/ui/search):
// Zhuyin -> pinyin as Sony's dictionary spells it, and the keyboard's typing,
// candidates (through a stand-in for the listsearch helper) and buttons.
// Needs QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1 (Qt 5.15).
Item {
    id: root
    width: 480
    height: 800

    Loader {
        id: loader
        y: 54
        width: 480
        height: 746
        source: "../../targets/nw-zx300/ui/search/ZhuyinKeyboard.qml"
    }
    SignalSpy { id: accepted; target: loader.item; signalName: "accepted" }
    SignalSpy { id: toSony; target: loader.item; signalName: "sonyKeyboard" }

    TestCase {
        name: "Zhuyin"
        when: windowShown
        property var kb: loader.item
        readonly property string dir: "file:///tmp/patchman-zhuyin-test"

        function readFile(url) {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", url, false)
            xhr.send()
            return xhr.responseText
        }
        function writeFile(url, text) {
            var xhr = new XMLHttpRequest()
            xhr.open("PUT", url, false)
            xhr.send(text)
        }
        // The helper's side: the keyboard's request, then an answer.
        function answer(pinyin, list) {
            var lines = []
            tryVerify(function () {
                lines = readFile(kb.requestUrl + "." + (kb.seq % 8)).split("\n")
                return lines[0] === String(kb.seq) && lines[4] === pinyin   // after the 40 ms debounce
            }, 2000, "request for " + pinyin)
            compare(lines.slice(1, 5), ["ime", "0", "0", pinyin])
            writeFile(kb.resultUrl, JSON.stringify({version: 1, seq: kb.seq, ok: true, pinyin: pinyin, candidates: list}))
            tryCompare(kb, "candidatesFor", pinyin, 2000)
        }
        function typeAll(symbols) {
            for (var i = 0; i < symbols.length; i++) kb.type(symbols[i])
        }
        function init() {
            kb.requestUrl = dir + "-req"
            kb.resultUrl = dir + "-result.json"
            writeFile(kb.resultUrl, "{}")
            kb.text = ""
            kb.clearSyllable()
            accepted.clear()
            toSony.clear()
        }

        function test_pinyin() {
            var cases = [
                ["ㄓ", "", "", "zhi"], ["ㄓ", "ㄨ", "ㄥ", "zhong"], ["ㄊ", "", "ㄞ", "tai"], ["", "ㄨ", "ㄢ", "wan"],
                ["", "ㄧ", "", "yi"], ["", "ㄧ", "ㄡ", "you"], ["ㄌ", "ㄧ", "ㄡ", "liu"], ["ㄉ", "ㄨ", "ㄟ", "dui"],
                ["ㄏ", "ㄨ", "ㄣ", "hun"], ["", "ㄩ", "", "yu"], ["", "ㄩ", "ㄝ", "yue"], ["", "ㄩ", "ㄥ", "yong"],
                ["ㄐ", "ㄩ", "", "ju"], ["ㄑ", "ㄩ", "ㄢ", "quan"], ["ㄒ", "ㄩ", "ㄥ", "xiong"], ["ㄋ", "ㄩ", "", "nv"],
                ["ㄌ", "ㄩ", "ㄝ", "lve"], ["ㄅ", "", "ㄛ", "bo"], ["", "", "ㄦ", "er"], ["ㄙ", "", "", "si"],
                ["ㄇ", "", "", "m"], ["ㄍ", "ㄩ", "", ""], ["ㄅ", "", "ㄦ", ""], ["", "", "", ""]
            ]
            for (var i = 0; i < cases.length; i++)
                compare(Zhuyin.toPinyin(cases[i][0], cases[i][1], cases[i][2]), cases[i][3], cases[i].join(" "))
            compare(Zhuyin.kind("ㄅ"), "initial")
            compare(Zhuyin.kind("ㄧ"), "medial")
            compare(Zhuyin.kind("ㄤ"), "final")
            compare(Zhuyin.kind("ˇ"), "tone")
            var all = 0
            for (i = 0; i < Zhuyin.ROWS.length; i++) all += Zhuyin.ROWS[i].length
            compare(all, 41)                                  // 37 symbols + 4 tone marks
        }
        function test_type_and_choose() {
            typeAll(["ㄓ", "ㄨ", "ㄥ"])
            compare(kb.composing, "ㄓㄨㄥ")
            compare(kb.pinyin, "zhong")
            answer("zhong", ["中", "鐘", "種"])
            var list = findChild(kb, "zhuyinCandidates")
            compare(list.count, 3)
            tryVerify(function () { return list.itemAt(70, 30) !== null }, 2000)
            mouseClick(list, 70, 30)                          // second candidate
            compare(kb.text, "鐘")
            compare(kb.composing, "")
        }
        function test_same_kind_replaces() {
            typeAll(["ㄅ", "ㄆ", "ㄚ"])
            compare(kb.composing, "ㄆㄚ")
            kb.type("ˇ")
            compare(kb.composing, "ㄆㄚˇ")
            kb.type("ˉ")                                      // first tone is not written
            compare(kb.composing, "ㄆㄚ")
            compare(kb.tone, "ˉ")
        }
        function test_new_syllable_takes_first_candidate() {
            typeAll(["ㄊ", "ㄞ", "ˊ"])
            answer("tai2", ["臺", "台"])
            typeAll(["ㄨ", "ㄢ"])
            compare(kb.text, "臺")
            compare(kb.composing, "ㄨㄢ")
        }
        function test_tone_asks_again() {
            typeAll(["ㄑ", "ㄧ"])
            answer("qi", ["七", "起", "氣", "器"])
            kb.type("ˋ")
            compare(kb.query, "qi4")
            compare(findChild(kb, "zhuyinCandidates").count, 0)    // the toneless list is not shown for qi4
            answer("qi4", ["氣", "器", "棄"])
            compare(findChild(kb, "zhuyinCandidates").count, 3)
            kb.type("ˉ")
            compare(kb.query, "qi1")
            kb.backspace()                                        // the tone goes: back to the toneless list
            compare(kb.query, "qi")
        }
        function test_backspace() {
            kb.text = "台"
            typeAll(["ㄨ", "ㄢ", "ˋ"])
            kb.backspace()
            compare(kb.composing, "ㄨㄢ")
            kb.backspace(); kb.backspace()
            compare(kb.composing, "")
            kb.backspace()
            compare(kb.text, "")
            mouseClick(findChild(kb, "zhuyinBackspace"))      // nothing left: no error
        }
        function test_ok_takes_pending_syllable() {
            kb.text = "周"
            typeAll(["ㄐ", "ㄧ", "ㄝ"])
            answer("jie", ["杰", "傑"])
            mouseClick(findChild(kb, "zhuyinOk"))
            compare(accepted.count, 1)
            compare(accepted.signalArguments[0][0], "周杰")
        }
        function test_no_dictionary() {
            kb.answerTimeout = 200
            typeAll(["ㄇ", "ㄚ"])
            tryCompare(kb, "dictionaryMissing", true, 2000)
            kb.answerTimeout = 1500
        }
        function test_back_to_sony_keyboard() {
            kb.text = "愛"
            mouseClick(findChild(kb, "zhuyinSony"))
            compare(toSony.count, 1)
            compare(toSony.signalArguments[0][0], "愛")
        }
        function test_keys_type_symbols() {
            mouseClick(kb, 2 + Math.floor(480 / 11) * 0.5, 296 + 10)   // first key: ㄅ
            compare(kb.initial, "ㄅ")
        }
    }
}
