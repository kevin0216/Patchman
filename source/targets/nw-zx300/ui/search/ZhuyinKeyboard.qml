import QtQuick 2.3
import "Zhuyin.js" as Zhuyin
import "../i18n/PatchmanText.js" as PmText

// Patchman NW-ZX300 port: Zhuyin (Bopomofo) keyboard.
// Type a syllable (initial, medial, rhyme, tone; a later symbol of the same
// kind replaces the earlier one), then tap a character in the candidate strip.
// Candidates come from Sony's own Chinese input dictionary on the player,
// through Patchman's listsearch helper ("ime" requests, see listsearch.cpp).
// Keys in Sony's 12-key keyboard colours. Qt 5.3, ES5.
//
// r42: one of the keyboards of Sony's text popup (PopupKeyboards.qml puts it where Sony's
// keyboards go, under Sony's title, input field and Cancel / OK). It types into `target`, Sony's
// input field (a TextInput: its cursor, selection and maximum length), or into `text` without one.
// The syllable being typed shows at the left of the candidate strip. Layouts: Zhuyin, 26-key
// English (英 / 中 switch between them) and numbers and symbols (123); the globe key (`globe`)
// goes to the next keyboard checked in Settings.
Rectangle {
    id: kb
    // r37: follows a change of Sony's language (its own "+ viewstyle.empty_string" pattern).
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    objectName: "patchmanZhuyinKeyboard"
    color: "black"

    property Item target: null
    property string text: ""
    property string layout: "zhuyin"          // "zhuyin", "english" or "symbols"
    property string letters: "zhuyin"         // the letter layout 123 goes back to
    property bool allowZhuyin: true           // false in fields for Latin text only
    property bool allowLetters: true          // false in fields for numbers only
    property bool globeVisible: false
    property int shift: 0                     // English: 0 off, 1 the next letter, 2 caps lock
    property string initial: ""
    property string medial: ""
    property string rhyme: ""
    property string tone: ""              // "" none yet, "ˉ" first tone, or ˊ ˇ ˋ ˙
    property var candidates: []
    property string candidatesFor: ""
    property string requestUrl: "file:///data/sony-peq/runtime/search-req"
    property string resultUrl: "file:///data/sony-peq/runtime/ime-result.json"
    property int answerTimeout: 1500
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    property string sonyImages: "qrc:/"
    signal globe()

    readonly property string composing: initial + medial + rhyme + (tone && tone !== "ˉ" ? tone : "")
    readonly property string pinyin: Zhuyin.toPinyin(initial, medial, rhyme)
    // What the helper is asked: the syllable, plus the tone digit once a tone
    // is typed ("qi4"; ˉ 1, ˊ 2, ˇ 3, ˋ 4, ˙ 5), so it can keep only the
    // characters that take that tone.
    readonly property string toneDigit: ({"ˉ": "1", "ˊ": "2", "ˇ": "3", "ˋ": "4", "˙": "5"})[tone] || ""
    readonly property string query: pinyin.length ? pinyin + toneDigit : ""
    readonly property bool dictionaryMissing: lookupFailed && pinyin.length > 0

    // ---- the text ----------------------------------------------------------------

    function insertText(value) {
        if (!value.length) return
        if (!target) { text += value; return }
        if (target.selectionStart !== target.selectionEnd) target.remove(target.selectionStart, target.selectionEnd)
        var at = target.cursorPosition, before = target.text.length
        target.insert(at, value)                       // the field keeps its maximum length
        target.cursorPosition = Math.min(target.text.length, at + target.text.length - before)
    }
    function deleteBack() {
        if (!target) {
            var n = text.length > 1 && isLowSurrogate(text.charCodeAt(text.length - 1)) ? 2 : 1
            text = text.slice(0, Math.max(0, text.length - n))
            return
        }
        if (target.selectionStart !== target.selectionEnd) { target.remove(target.selectionStart, target.selectionEnd); return }
        var at = target.cursorPosition
        if (at <= 0) return
        var from = at > 1 && isLowSurrogate(target.text.charCodeAt(at - 1)) ? at - 2 : at - 1
        target.remove(from, at)
        target.cursorPosition = from
    }
    function isLowSurrogate(c) { return c >= 0xdc00 && c <= 0xdfff }

    // ---- composing ------------------------------------------------------------

    function type(symbol) {
        var kind = Zhuyin.kind(symbol)
        if (!kind) return
        if (kind === "tone") {
            if (!initial && !medial && !rhyme) return
            tone = symbol
            return
        }
        // After a tone a new syllable starts: the first candidate is taken.
        if (tone) commitFirst()
        if (kind === "initial") initial = symbol
        else if (kind === "medial") medial = symbol
        else rhyme = symbol
    }
    function backspace() {
        if (tone) tone = ""
        else if (rhyme) rhyme = ""
        else if (medial) medial = ""
        else if (initial) initial = ""
        else deleteBack()
    }
    function clearSyllable() {
        initial = ""; medial = ""; rhyme = ""; tone = ""
        candidates = []
        candidatesFor = ""
    }
    function choose(value) {
        insertText(value)
        clearSyllable()
    }
    // A syllable left over when OK or a new syllable comes: its first candidate.
    function commitFirst() {
        if (candidatesFor === query && candidates.length) choose(candidates[0])
        else clearSyllable()
    }
    // OK in Sony's popup (and a change of keyboard): the syllable being typed goes into the text.
    function commit() {
        if (composing.length) commitFirst()
    }
    // Letters and symbols: a syllable being typed is taken first.
    function typeText(value) {
        commit()
        if (layout === "english" && shift) {
            value = value.toUpperCase()
            if (shift === 1) shift = 0
        }
        insertText(value)
    }
    // The space key: the first tone while a syllable has none, its first candidate once it has one,
    // otherwise a space.
    function space() {
        if (layout === "zhuyin" && composing.length) {
            if (!tone) type("ˉ")
            else if (candidatesFor === query && candidates.length) commitFirst()
            return
        }
        insertText(" ")
    }
    function setLayout(value) {
        if (value === "zhuyin" && !allowZhuyin) value = "english"
        if (value !== "symbols" && !allowLetters) value = "symbols"
        commit()
        if (value !== "symbols") letters = value
        layout = value
        shift = 0
    }
    function tapShift() { shift = shift === 0 ? 1 : shift === 1 ? 2 : 0 }

    // ---- candidates (listsearch "ime") ------------------------------------------

    property double seq: 0
    property double askedAt: 0
    property bool reading: false
    property bool lookupFailed: false
    onQueryChanged: {
        candidates = []
        candidatesFor = ""
        lookupFailed = false
        if (query.length) askLater.restart()
        else { askLater.stop(); poll.stop() }
    }
    Timer { id: askLater; interval: 40; onTriggered: kb.ask() }
    function ask() {
        var s = Date.now() % 1000000000
        seq = s === seq ? s + 1 : s
        askedAt = Date.now()
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", requestUrl + "." + (seq % 8))
        xhr.send(seq + "\nime\n0\n0\n" + query + "\n")
        poll.restart()
    }
    Timer {
        id: poll
        interval: 40
        repeat: true
        onTriggered: {
            if (Date.now() - kb.askedAt > kb.answerTimeout) { stop(); kb.lookupFailed = true; return }
            if (kb.reading) return
            kb.reading = true
            var want = kb.seq, xhr = new XMLHttpRequest()
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE) return
                kb.reading = false
                var data = null
                try { data = JSON.parse(xhr.responseText) } catch (error) {}
                if (!data || data.version !== 1 || data.seq !== want || want !== kb.seq) return
                poll.stop()
                if (!data.ok) { kb.lookupFailed = true; return }
                kb.candidates = data.candidates || []
                kb.candidatesFor = data.pinyin
            }
            xhr.open("GET", kb.resultUrl + "?r=" + Date.now())
            xhr.send()
        }
    }

    // ---- layout -----------------------------------------------------------------

    MouseArea { anchors.fill: parent }       // nothing underneath takes taps

    // Candidate strip: the syllable being typed, then its characters.
    Item {
        id: strip
        width: parent.width
        height: 60
        Rectangle { anchors.fill: parent; color: "#111111" }
        Rectangle {
            id: composingBox
            x: 4
            width: kb.composing.length ? composingText.implicitWidth + 20 : 0
            height: parent.height
            visible: kb.composing.length > 0
            color: "transparent"
            Text {
                id: composingText
                objectName: "zhuyinComposing"
                anchors.centerIn: parent
                text: kb.composing
                color: "#c0c0c0"
                font.family: kb.fontFamily
                font.pixelSize: 30
                font.underline: true
            }
        }
        ListView {
            id: candidateList
            objectName: "zhuyinCandidates"
            x: composingBox.width + composingBox.x
            width: parent.width - x
            height: parent.height
            orientation: ListView.Horizontal
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: kb.candidatesFor === kb.query ? kb.candidates : []
            delegate: Item {
                width: Math.max(56, label.implicitWidth + 24)
                height: candidateList.height
                Rectangle { anchors.fill: parent; anchors.margins: 4; radius: 4; color: "#333333"; visible: tap.pressed }
                Text {
                    id: label
                    anchors.centerIn: parent
                    text: modelData
                    color: "white"
                    font.family: kb.fontFamily
                    font.pixelSize: 34
                }
                MouseArea { id: tap; anchors.fill: parent; onClicked: kb.choose(modelData) }
            }
        }
        Text {
            anchors.centerIn: candidateList
            visible: candidateList.count === 0
            text: (kb.dictionaryMissing ? PmText.t("Dictionary unavailable") : kb.pinyin.length ? "…" : "") + pmLang
            color: "#989898"
            font.family: kb.fontFamily
            font.pixelSize: 20
        }
    }

    // Keys. Zhuyin: Taiwan's standard layout, 11 keys a row; English and symbols: 10.
    readonly property int keysTop: strip.height
    readonly property real rowHeight: Math.floor((height - keysTop) / (layout === "zhuyin" ? 5 : 4))
    readonly property int sideWidth: Math.floor(width * 0.15)
    Column {
        id: zhuyinKeys
        y: kb.keysTop
        width: parent.width
        visible: kb.layout === "zhuyin"
        Repeater {
            model: Zhuyin.ROWS
            Row {
                property var symbols: modelData
                anchors.horizontalCenter: parent.horizontalCenter
                Repeater {
                    model: symbols
                    ZhuyinKey {
                        width: Math.floor(kb.width / 11)
                        height: kb.rowHeight
                        label: modelData
                        labelSize: Zhuyin.kind(modelData) === "tone" ? 34 : 30
                        onTapped: kb.type(modelData)
                    }
                }
            }
        }
    }
    Column {
        id: letterKeys
        objectName: "zhuyinLetterKeys"
        y: kb.keysTop
        width: parent.width
        visible: kb.layout !== "zhuyin"
        readonly property var rows: kb.layout === "symbols" ? Zhuyin.SYMBOLS : Zhuyin.LETTERS
        Repeater {
            model: letterKeys.rows.length
            Row {
                id: letterRow
                readonly property var keys: letterKeys.rows[index]
                readonly property bool withShift: kb.layout === "english" && index === 2
                anchors.horizontalCenter: parent.horizontalCenter
                ZhuyinKey {
                    objectName: letterRow.withShift ? "zhuyinShift" : ""
                    visible: letterRow.withShift
                    width: visible ? Math.floor(kb.width / 10) : 0
                    height: kb.rowHeight
                    glyph: "shift"
                    on: kb.shift > 0
                    onTapped: kb.tapShift()
                }
                Repeater {
                    model: letterRow.keys
                    ZhuyinKey {
                        width: Math.floor(kb.width / 10)
                        height: kb.rowHeight
                        label: kb.layout === "english" && kb.shift ? modelData.toUpperCase() : modelData
                        labelSize: 30
                        onTapped: kb.typeText(modelData)
                    }
                }
            }
        }
    }
    // The bottom row: globe, 英 / 中, 123 / back to letters, space (一聲 while a syllable is typed), backspace.
    Row {
        id: bottomRow
        y: kb.keysTop + kb.rowHeight * (kb.layout === "zhuyin" ? 4 : 3)
        ZhuyinKey {
            objectName: "zhuyinGlobe"
            visible: kb.globeVisible
            width: visible ? kb.sideWidth : 0
            height: kb.rowHeight
            glyph: "globe"
            onTapped: { kb.commit(); kb.globe() }
        }
        ZhuyinKey {
            objectName: "zhuyinLang"
            visible: kb.allowZhuyin && kb.allowLetters && kb.layout !== "symbols"
            width: visible ? kb.sideWidth : 0
            height: kb.rowHeight
            label: kb.layout === "zhuyin" ? "英" : "中"
            labelSize: 28
            onTapped: kb.setLayout(kb.layout === "zhuyin" ? "english" : "zhuyin")
        }
        ZhuyinKey {
            objectName: "zhuyinNumbers"
            visible: kb.allowLetters
            width: visible ? kb.sideWidth : 0
            height: kb.rowHeight
            label: kb.layout !== "symbols" ? "123" : kb.letters === "zhuyin" ? "ㄅㄆㄇ" : "ABC"
            labelSize: kb.layout !== "symbols" || kb.letters !== "zhuyin" ? 24 : 20
            onTapped: kb.setLayout(kb.layout === "symbols" ? kb.letters : "symbols")
        }
        ZhuyinKey {
            objectName: "zhuyinSpace"
            width: kb.width - kb.sideWidth * ((kb.globeVisible ? 1 : 0) + (kb.allowZhuyin && kb.allowLetters && kb.layout !== "symbols" ? 1 : 0) + (kb.allowLetters ? 1 : 0) + 1)
            height: kb.rowHeight
            readonly property bool toneKey: kb.layout === "zhuyin" && kb.composing.length > 0
            glyph: toneKey ? "" : "space"
            label: toneKey ? (kb.tone ? "選字" : "一聲") : ""
            labelSize: 22
            onTapped: kb.space()
        }
        ZhuyinKey {
            objectName: "zhuyinBackspace"
            width: kb.sideWidth
            height: kb.rowHeight
            glyph: "backspace"
            onTapped: kb.backspace()
        }
    }
}
