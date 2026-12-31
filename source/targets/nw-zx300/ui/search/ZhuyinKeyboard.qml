import QtQuick 2.3
import "Zhuyin.js" as Zhuyin
import "../i18n/PatchmanText.js" as PmText

// Zhuyin (Bopomofo) keyboard for Sony's text popup
Rectangle {
    id: kb
    // Follow Sony's language change (read in each text, a property would keep "" and never tell)
    function pmLang() { return typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : "" }
    objectName: "patchmanZhuyinKeyboard"
    color: "black"

    property Item target: null
    property string text: ""
    property string layout: "zhuyin"          // "zhuyin", "english" or "symbols"
    property string letters: "zhuyin"         // letter layout 123 goes back to
    property bool allowZhuyin: true           // false in Latin-only fields
    property bool allowLetters: true          // false in number-only fields
    property bool globeVisible: false
    property int shift: 0                     // English: 0 off, 1 next letter, 2 caps lock
    property string initial: ""
    property string medial: ""
    property string rhyme: ""
    property string tone: ""              // "" none yet, "ˉ" first tone, or ˊ ˇ ˋ ˙
    property var done: []                 // syllables typed before this one ({initial, medial, rhyme, tone})
    readonly property int maxSyllables: 6
    property var candidates: []
    property var candidateTakes: []       // syllables each candidate uses (0 or missing: all)
    property string candidatesFor: ""
    property string requestUrl: "file:///data/sony-peq/runtime/search-req"
    property string resultUrl: "file:///data/sony-peq/runtime/ime-result.json"
    property int answerTimeout: 1500
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    property string sonyImages: "qrc:/"
    signal globe()

    readonly property var current: ({ initial: initial, medial: medial, rhyme: rhyme, tone: tone })
    readonly property string composing: done.map(written).join("") + written(current)
    readonly property string pinyin: Zhuyin.toPinyin(initial, medial, rhyme)
    // Helper query: one syllable plus the tone digit ("qi4"); several as "z:ㄊㄧㄢ=tian ㄑㄧˋ=qi4"
    readonly property string toneDigit: digit(tone)
    readonly property string query: done.length ? "z:" + done.concat([current]).map(token).join(" ")
        : pinyin.length ? pinyin + toneDigit : ""
    function written(s) { return s.initial + s.medial + s.rhyme + (s.tone && s.tone !== "ˉ" ? s.tone : "") }
    function digit(t) { return ({"ˉ": "1", "ˊ": "2", "ˇ": "3", "ˋ": "4", "˙": "5"})[t] || "" }
    function token(s) { return s.initial + s.medial + s.rhyme + s.tone + "=" + Zhuyin.toPinyin(s.initial, s.medial, s.rhyme) + digit(s.tone) }
    readonly property bool dictionaryMissing: lookupFailed && pinyin.length > 0

    //////////
    // Text //
    //////////

    function insertText(value) {
        if (!value.length) return
        if (!target) { text += value; return }
        if (target.selectionStart !== target.selectionEnd) target.remove(target.selectionStart, target.selectionEnd)
        var at = target.cursorPosition, before = target.text.length
        target.insert(at, value)                       // field keeps its max length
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

    ///////////////
    // Composing //
    ///////////////

    // Initials that are a syllable on their own (ㄓ zhi … ㄙ si)
    readonly property string wholeInitials: "ㄓㄔㄕㄖㄗㄘㄙ"
    function type(symbol) {
        var kind = Zhuyin.kind(symbol)
        if (!kind) return
        if (kind === "tone") {
            if (!initial && !medial && !rhyme) return
            tone = symbol
            return
        }
        // If the syllable can't take this symbol, then the next syllable starts (a lone ㄅ…ㄒ is replaced)
        var next = tone !== ""
            || (kind === "initial" && (medial !== "" || rhyme !== "" || (initial !== "" && wholeInitials.indexOf(initial) >= 0)))
            || (kind === "medial" && (medial !== "" || rhyme !== ""))
            || (kind === "final" && rhyme !== "")
        if (next) {
            // Six at most: the first candidate takes the start
            if (done.length + 1 >= maxSyllables) {
                if (candidatesFor !== query || !candidates.length) return
                commitFirst()
            }
            if (composing.length) {
                done = done.concat([current])
                initial = ""; medial = ""; rhyme = ""; tone = ""
            }
        }
        if (kind === "initial") initial = symbol
        else if (kind === "medial") medial = symbol
        else rhyme = symbol
    }
    function backspace() {
        if (tone) tone = ""
        else if (rhyme) rhyme = ""
        else if (medial) medial = ""
        else if (initial) initial = ""
        else { deleteBack(); return }
        // Syllable gone: back into the one before
        if (!initial && !medial && !rhyme && done.length) setSyllables(done)
    }
    function setSyllables(list) {
        var last = list.length ? list[list.length - 1] : { initial: "", medial: "", rhyme: "", tone: "" }
        done = list.slice(0, Math.max(0, list.length - 1))
        initial = last.initial; medial = last.medial; rhyme = last.rhyme; tone = last.tone
    }
    function clearSyllable() {
        initial = ""; medial = ""; rhyme = ""; tone = ""
        done = []
        candidates = []
        candidateTakes = []
        candidatesFor = ""
    }
    // A candidate uses `takes` syllables from the start (0 or missing: all); the rest stay typed
    function choose(value, takes) {
        insertText(value)
        var all = done.concat([current])
        if (!takes || takes >= all.length) clearSyllable()
        else setSyllables(all.slice(takes))
    }
    // Space or the sixth syllable: the first candidate
    function commitFirst() {
        if (candidatesFor === query && candidates.length) choose(candidates[0], candidateTakes[0])
        else clearSyllable()
    }
    // OK or a keyboard change: the syllables being typed go in (what the first candidate leaves is dropped)
    function commit() {
        if (composing.length) commitFirst()
        clearSyllable()
    }
    // letters and symbols: a syllable being typed is taken first
    function typeText(value) {
        commit()
        if (layout === "english" && shift) {
            value = value.toUpperCase()
            if (shift === 1) shift = 0
        }
        insertText(value)
    }
    // Space key: first tone, then first candidate, otherwise a space
    function space() {
        if (layout === "zhuyin" && composing.length) {
            if (!tone && !done.length) type("ˉ")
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

    ///////////////////////////////////
    // Candidates (listsearch "ime") //
    ///////////////////////////////////

    property double seq: 0
    property double askedAt: 0
    property bool reading: false
    property bool lookupFailed: false
    onQueryChanged: {
        candidates = []
        candidateTakes = []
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
                kb.candidateTakes = data.takes || []
                kb.candidatesFor = data.pinyin
            }
            xhr.open("GET", kb.resultUrl + "?r=" + Date.now())
            xhr.send()
        }
    }

    ////////////
    // Layout //
    ////////////

    MouseArea { anchors.fill: parent }       // block taps underneath

    // Candidate strip: syllable being typed, then its characters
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
                MouseArea { id: tap; anchors.fill: parent; onClicked: kb.choose(modelData, kb.candidateTakes[index]) }
            }
        }
        Text {
            anchors.centerIn: candidateList
            visible: candidateList.count === 0
            text: (kb.dictionaryMissing ? PmText.t("Dictionary unavailable") : kb.pinyin.length ? "…" : "") + pmLang()
            color: "#989898"
            font.family: kb.fontFamily
            font.pixelSize: 20
        }
    }

    // Keys: Zhuyin 11 a row, English and symbols 10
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
    // Bottom row: globe, 英 / 中, 123 / letters, space, backspace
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
            label: toneKey ? (kb.tone || kb.done.length ? "選字" : "一聲") : ""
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
