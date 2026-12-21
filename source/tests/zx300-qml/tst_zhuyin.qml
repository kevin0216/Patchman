import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/search/Zhuyin.js" as Zhuyin

// Zhuyin keyboard test (ui/search)
Item {
    id: root
    width: 480
    height: 800

    // ======================================================================================== //
    //   Stand-ins
    // Sony's input field: a TextInput with a maximum length
    TextInput {
        id: field
        y: 170
        width: 480
        height: 105
        maximumLength: 64
    }
    Loader {
        id: loader
        y: 335
        width: 480
        height: 393                 // Sony's keyboard area in the popup (y 335 to 728)
        source: "../../targets/nw-zx300/ui/search/ZhuyinKeyboard.qml"
        onLoaded: item.target = field
    }
    SignalSpy { id: globe; target: loader.item; signalName: "globe" }

    // ======================================================================================== //
    //   Helpers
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
        // Helper's side: keyboard's request, then an answer
        function answer(pinyin, list, takes) {
            var lines = []
            tryVerify(function () {
                lines = readFile(kb.requestUrl + "." + (kb.seq % 8)).split("\n")
                return lines[0] === String(kb.seq) && lines[4] === pinyin   // after the 40 ms debounce
            }, 2000, "request for " + pinyin)
            compare(lines.slice(1, 5), ["ime", "0", "0", pinyin])
            var data = {version: 1, seq: kb.seq, ok: true, pinyin: pinyin, candidates: list}
            if (takes) data.takes = takes
            writeFile(kb.resultUrl, JSON.stringify(data))
            tryCompare(kb, "candidatesFor", pinyin, 2000)
        }
        function typeAll(symbols) {
            for (var i = 0; i < symbols.length; i++) kb.type(symbols[i])
        }
        function key(name) { wait(50); return findChild(kb, name) }
        // Key showing `label` in the letter rows (once placed)
        function letterKey(label) {
            wait(50)
            var rows = findChild(kb, "zhuyinLetterKeys")
            var found = null
            function walk(item) {
                for (var i = 0; i < item.children.length && !found; i++) {
                    var c = item.children[i]
                    if (c.label === label && c.visible && c.width > 0) found = c
                    else walk(c)
                }
            }
            walk(rows)
            return found
        }
        function init() {
            kb.requestUrl = dir + "-req"
            kb.resultUrl = dir + "-result.json"
            writeFile(kb.resultUrl, "{}")
            kb.seq = 0                                        // an earlier test's request is not this one's
            kb.target = field
            field.text = ""
            field.cursorPosition = 0
            kb.text = ""
            kb.clearSyllable()
            kb.allowZhuyin = true
            kb.allowLetters = true
            kb.globeVisible = false
            kb.setLayout("zhuyin")
            globe.clear()
        }

        // ==================================================================================== //
        //   Tests
        // Pinyin spelling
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
            var letters = Zhuyin.LETTERS.join(",").replace(/[,'-]/g, "")
            compare(letters.length, 26)                       // the 26 letters, once each
            compare(letters.split("").sort().join(""), "abcdefghijklmnopqrstuvwxyz")
        }
        // Type and choose
        function test_type_and_choose() {
            typeAll(["ㄓ", "ㄨ", "ㄥ"])
            compare(kb.composing, "ㄓㄨㄥ")
            compare(kb.pinyin, "zhong")
            compare(findChild(kb, "zhuyinComposing").text, "ㄓㄨㄥ")   // in the strip, left of the candidates
            answer("zhong", ["中", "鐘", "種"])
            var list = findChild(kb, "zhuyinCandidates")
            compare(list.count, 3)
            tryVerify(function () { return list.itemAt(70, 30) !== null }, 2000)
            mouseClick(list, 70, 30)                          // second candidate
            compare(field.text, "鐘")
            compare(field.cursorPosition, 1)
            compare(kb.composing, "")
        }
        // Inserts at the cursor
        function test_inserts_at_the_cursor() {
            field.text = "周倫"
            field.cursorPosition = 1
            typeAll(["ㄐ", "ㄧ", "ㄝ"])
            answer("jie", ["杰", "傑"])
            kb.choose("杰")
            compare(field.text, "周杰倫")
            compare(field.cursorPosition, 2)
            kb.backspace()                                    // deletes before the cursor
            compare(field.text, "周倫")
            compare(field.cursorPosition, 1)
        }
        // Field keeps its maximum length
        function test_field_keeps_its_maximum_length() {
            field.maximumLength = 3
            field.text = "ab"
            field.cursorPosition = 2
            kb.setLayout("english")
            kb.typeText("c")
            kb.typeText("d")
            compare(field.text, "abc")
            field.maximumLength = 64
        }
        // Same kind replaces
        function test_same_kind_replaces() {
            typeAll(["ㄅ", "ㄆ", "ㄚ"])
            compare(kb.composing, "ㄆㄚ")
            kb.type("ˇ")
            compare(kb.composing, "ㄆㄚˇ")
            kb.type("ˉ")                                      // first tone is not written
            compare(kb.composing, "ㄆㄚ")
            compare(kb.tone, "ˉ")
        }
        // Several syllables: a phrase for all of them
        function test_several_syllables() {
            typeAll(["ㄊ", "ㄧ", "ㄢ", "ㄑ", "ㄧ"])
            compare(kb.composing, "ㄊㄧㄢㄑㄧ")
            compare(kb.done.length, 1)
            compare(kb.query, "z:ㄊㄧㄢ=tian ㄑㄧ=qi")
            answer("z:ㄊㄧㄢ=tian ㄑㄧ=qi", ["天氣", "田七", "天", "田"], [2, 2, 1, 1])
            var list = findChild(kb, "zhuyinCandidates")
            compare(list.count, 4)
            tryVerify(function () { return list.itemAt(30, 30) !== null }, 2000)
            mouseClick(list, 30, 30)
            compare(field.text, "天氣")
            compare(kb.composing, "")
            compare(kb.done.length, 0)
        }
        // A tone ends the syllable: the next one follows it
        function test_tone_then_next_syllable() {
            typeAll(["ㄊ", "ㄞ", "ˊ", "ㄨ", "ㄢ"])
            compare(field.text, "")
            compare(kb.composing, "ㄊㄞˊㄨㄢ")
            compare(kb.query, "z:ㄊㄞˊ=tai2 ㄨㄢ=wan")
        }
        // One character takes the first syllable, the rest stay typed
        function test_character_takes_one_syllable() {
            typeAll(["ㄊ", "ㄧ", "ㄢ", "ㄑ", "ㄧ", "ˋ"])
            answer("z:ㄊㄧㄢ=tian ㄑㄧˋ=qi4", ["天氣", "田"], [2, 1])
            kb.choose("田", kb.candidateTakes[1])
            compare(field.text, "田")
            compare(kb.composing, "ㄑㄧˋ")
            compare(kb.done.length, 0)
            compare(kb.query, "qi4")
        }
        // Backspace goes back into the syllable before
        function test_backspace_across_syllables() {
            typeAll(["ㄊ", "ㄧ", "ㄢ", "ㄑ"])
            compare(kb.query, "z:ㄊㄧㄢ=tian ㄑ=q")
            kb.backspace()
            compare(kb.composing, "ㄊㄧㄢ")
            compare(kb.done.length, 0)
            compare(kb.query, "tian")
            kb.backspace()
            compare(kb.composing, "ㄊㄧ")
        }
        // ㄓ…ㄙ alone are syllables: the next initial starts a new one
        function test_whole_initials() {
            typeAll(["ㄓ", "ㄕ"])
            compare(kb.composing, "ㄓㄕ")
            compare(kb.query, "z:ㄓ=zhi ㄕ=shi")
            kb.clearSyllable()
            typeAll(["ㄓ", "ㄨ", "ㄥ", "ㄨ", "ㄣ"])      // ㄓㄨㄥ then ㄨㄣ
            compare(kb.query, "z:ㄓㄨㄥ=zhong ㄨㄣ=wen")
        }
        // Space with several syllables: the first candidate
        function test_space_with_several_syllables() {
            var space = key("zhuyinSpace")
            typeAll(["ㄏ", "ㄣ", "ㄏ", "ㄠ"])
            compare(space.label, "選字")
            answer("z:ㄏㄣ=hen ㄏㄠ=hao", ["很好", "很"], [2, 1])
            mouseClick(space)
            compare(field.text, "很好")
            compare(kb.composing, "")
        }
        // Six syllables at most: the seventh takes the first candidate
        function test_six_syllables() {
            typeAll(["ㄕ", "ㄕ", "ㄕ", "ㄕ", "ㄕ", "ㄕ"])
            compare(kb.done.length, 5)
            kb.type("ㄕ")                                         // no candidates yet: not taken
            compare(kb.done.length, 5)
            var q = kb.query
            answer(q, ["事實", "是"], [2, 1])
            kb.type("ㄕ")
            compare(field.text, "事實")
            compare(kb.composing, "ㄕㄕㄕㄕㄕ")
        }
        // OK takes the first candidate for several syllables
        function test_commit_several() {
            typeAll(["ㄊ", "ㄧ", "ㄢ", "ㄑ", "ㄧ"])
            answer("z:ㄊㄧㄢ=tian ㄑㄧ=qi", ["天氣"], [2])
            kb.commit()
            compare(field.text, "天氣")
            compare(kb.composing, "")
        }
        // Tone asks again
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
        // Space key
        function test_space_key() {
            var space = key("zhuyinSpace")
            mouseClick(space)                                 // nothing typed: a space
            compare(field.text, " ")
            typeAll(["ㄇ", "ㄚ"])
            compare(space.label, "一聲")
            mouseClick(space)                                 // a syllable: its first tone
            compare(kb.tone, "ˉ")
            compare(kb.query, "ma1")
            compare(space.label, "選字")
            mouseClick(space)                                 // no candidates yet: nothing is lost
            compare(kb.composing, "ㄇㄚ")
            answer("ma1", ["媽", "嗎"])
            mouseClick(space)                                 // then the first candidate
            compare(field.text, " 媽")
        }
        // Backspace
        function test_backspace() {
            field.text = "台"
            field.cursorPosition = 1
            typeAll(["ㄨ", "ㄢ", "ˋ"])
            kb.backspace()
            compare(kb.composing, "ㄨㄢ")
            kb.backspace(); kb.backspace()
            compare(kb.composing, "")
            kb.backspace()
            compare(field.text, "")
            mouseClick(key("zhuyinBackspace"))                // nothing left: no error
        }
        // Commit takes the pending syllable
        function test_commit_takes_pending_syllable() {
            field.text = "周"
            field.cursorPosition = 1
            typeAll(["ㄐ", "ㄧ", "ㄝ"])
            answer("jie", ["杰", "傑"])
            kb.commit()                                       // Sony's OK (or Cancel) pressed
            compare(field.text, "周杰")
            compare(kb.composing, "")
        }
        // No dictionary
        function test_no_dictionary() {
            kb.answerTimeout = 200
            typeAll(["ㄇ", "ㄚ"])
            tryCompare(kb, "dictionaryMissing", true, 2000)
            kb.answerTimeout = 1500
        }
        // Keys type symbols
        function test_keys_type_symbols() {
            mouseClick(kb, 2 + Math.floor(480 / 11) * 0.5, 60 + 10)   // first key: ㄅ
            compare(kb.initial, "ㄅ")
        }
        // Keys fit the area
        function test_keys_fit_the_area() {
            var bottom = key("zhuyinBackspace")
            var p = bottom.mapToItem(kb, 0, 0)
            verify(p.y + bottom.height <= kb.height, "bottom row inside the keyboard")
            verify(bottom.height >= 60, "keys at least 60 px tall: " + bottom.height)
        }
        // 英 / 中 switch Zhuyin and the 26-key English layout, same field
        function test_english_layout() {
            typeAll(["ㄐ", "ㄧ", "ㄝ"])

            answer("jie", ["杰", "傑"])
            var lang = key("zhuyinLang")
            compare(lang.label, "英")
            mouseClick(lang)                                  // the syllable typed goes in first
            compare(kb.layout, "english")
            compare(field.text, "杰")
            verify(findChild(kb, "zhuyinLetterKeys").visible)
            mouseClick(letterKey("q"))
            mouseClick(letterKey("w"))
            mouseClick(key("zhuyinSpace"))
            compare(field.text, "杰qw ")
            compare(lang.label, "中")
            mouseClick(lang)
            compare(kb.layout, "zhuyin")
        }
        // QWERTY rows
        function test_qwerty_rows() {
            kb.setLayout("english")
            var q = letterKey("q"), p = letterKey("p"), a = letterKey("a"), z = letterKey("z")
            verify(q && p && a && z)
            compare(q.width, 48)
            var qy = q.mapToItem(kb, 0, 0).y, ay = a.mapToItem(kb, 0, 0).y, zy = z.mapToItem(kb, 0, 0).y
            verify(qy < ay && ay < zy, "three rows: qwerty, asdf, zxcv")
            compare(p.mapToItem(kb, 0, 0).x + p.width, 480)   // ten keys fill the row
            verify(q.height >= 75, "English keys are taller: " + q.height)
        }
        // Shift
        function test_shift() {
            kb.setLayout("english")
            var shift = key("zhuyinShift")
            verify(shift.visible)
            mouseClick(shift)                                 // one letter
            mouseClick(letterKey("A"))
            mouseClick(letterKey("b"))
            compare(field.text, "Ab")
            mouseClick(shift); mouseClick(shift)              // twice: caps lock
            mouseClick(letterKey("C"))
            mouseClick(letterKey("D"))
            compare(field.text, "AbCD")
            mouseClick(shift)
            mouseClick(letterKey("e"))
            compare(field.text, "AbCDe")
        }
        // Numbers and symbols
        function test_numbers_and_symbols() {
            var numbers = key("zhuyinNumbers")
            compare(numbers.label, "123")
            mouseClick(numbers)
            compare(kb.layout, "symbols")
            compare(numbers.label, "ㄅㄆㄇ")                  // back to Zhuyin
            compare(key("zhuyinShift"), null)                  // no shift here
            mouseClick(letterKey("1"))
            mouseClick(letterKey("9"))
            mouseClick(letterKey("&"))
            compare(field.text, "19&")
            mouseClick(numbers)
            compare(kb.layout, "zhuyin")
            kb.setLayout("english")
            mouseClick(numbers)
            compare(numbers.label, "ABC")
            mouseClick(numbers)
            compare(kb.layout, "english")
        }
        // Latin or number only fields (Sony's inputPanelImh, PopupKeyboards.qml)
        function test_latin_and_number_fields() {
            kb.allowZhuyin = false
            kb.setLayout("zhuyin")
            compare(kb.layout, "english")
            verify(!key("zhuyinLang").visible)
            kb.allowZhuyin = true
            kb.allowLetters = false
            kb.setLayout("english")
            compare(kb.layout, "symbols")
            verify(!key("zhuyinNumbers").visible)
            verify(!key("zhuyinLang").visible)
        }
        // Globe
        function test_globe() {
            verify(!key("zhuyinGlobe").visible)
            kb.globeVisible = true
            verify(key("zhuyinGlobe").visible)
            typeAll(["ㄇ", "ㄚ"])
            answer("ma", ["媽"])
            mouseClick(key("zhuyinGlobe"))                    // the syllable goes in, then the next keyboard
            compare(field.text, "媽")
            compare(globe.count, 1)
        }
        // Without a target
        function test_without_target() {
            kb.target = null
            kb.setLayout("english")
            kb.typeText("h")
            kb.typeText("i")
            compare(kb.text, "hi")
            kb.backspace()
            compare(kb.text, "h")
        }
    }
}
