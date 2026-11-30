import QtQuick 2.3
import "Zhuyin.js" as Zhuyin
import "../i18n/PatchmanText.js" as PmText

// Patchman NW-ZX300 port: Zhuyin (Bopomofo) keyboard for the search bar.
// Type a syllable (initial, medial, rhyme, tone; a later symbol of the same
// kind replaces the earlier one), then tap a character in the candidate strip.
// Candidates come from Sony's own Chinese input dictionary on the player,
// through Patchman's listsearch helper ("ime" requests, see listsearch.cpp).
// Laid out like Sony's text popup (title, input box, Cancel/OK in Sony's
// button frame) with the keys in Sony's 12-key keyboard colours. Qt 5.3, ES5.
Rectangle {
    id: kb
    // r37: follows a change of Sony's language (its own "+ viewstyle.empty_string" pattern).
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    objectName: "patchmanZhuyinKeyboard"
    color: "black"

    property string text: ""
    property string title: PmText.t("Search") + pmLang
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
    signal accepted(string value)
    signal canceled()
    signal sonyKeyboard(string value)

    readonly property string composing: initial + medial + rhyme + (tone && tone !== "ˉ" ? tone : "")
    readonly property string pinyin: Zhuyin.toPinyin(initial, medial, rhyme)
    // What the helper is asked: the syllable, plus the tone digit once a tone
    // is typed ("qi4"; ˉ 1, ˊ 2, ˇ 3, ˋ 4, ˙ 5), so it can keep only the
    // characters that take that tone.
    readonly property string toneDigit: ({"ˉ": "1", "ˊ": "2", "ˇ": "3", "ˋ": "4", "˙": "5"})[tone] || ""
    readonly property string query: pinyin.length ? pinyin + toneDigit : ""
    readonly property bool dictionaryMissing: lookupFailed && pinyin.length > 0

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
        else if (text.length) text = text.slice(0, -1)
    }
    function clearSyllable() {
        initial = ""; medial = ""; rhyme = ""; tone = ""
        candidates = []
        candidatesFor = ""
    }
    function choose(value) {
        text += value
        clearSyllable()
    }
    // A syllable left over when OK or a new syllable comes: its first candidate.
    function commitFirst() {
        if (candidatesFor === query && candidates.length) choose(candidates[0])
        else clearSyllable()
    }
    function finish() {
        if (composing.length) commitFirst()
        accepted(text)
    }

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

    // ---- layout (below the 54 px status bar, like Sony's popup) -----------------

    MouseArea { anchors.fill: parent }       // nothing underneath takes taps

    Text {
        x: 20
        y: 14
        height: 50
        verticalAlignment: Text.AlignVCenter
        text: kb.title
        color: "white"
        font.family: kb.fontFamily
        font.pixelSize: 26
        font.weight: Font.Light
    }
    Rectangle {
        id: field
        objectName: "zhuyinField"
        x: 0
        y: 64
        width: parent.width
        height: 96
        color: "#dcdcdc"
        Row {
            x: 18
            anchors.verticalCenter: parent.verticalCenter
            Text {
                objectName: "zhuyinText"
                text: kb.text
                color: "black"
                font.family: kb.fontFamily
                font.pixelSize: 32
            }
            Text {
                objectName: "zhuyinComposing"
                text: kb.composing
                color: "#606060"
                font.family: kb.fontFamily
                font.pixelSize: 32
                font.underline: true
            }
            Rectangle { width: 2; height: 36; color: "black"; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    Row {
        y: 162
        width: parent.width
        height: 58
        ZhuyinKey { objectName: "zhuyinCancel"; framed: true; sonyImages: kb.sonyImages; width: kb.width / 2; height: parent.height; label: PmText.t("Cancel") + kb.pmLang; labelSize: 24; onTapped: kb.canceled() }
        ZhuyinKey { objectName: "zhuyinOk"; framed: true; sonyImages: kb.sonyImages; width: kb.width / 2; height: parent.height; label: PmText.t("OK") + kb.pmLang; labelSize: 24; onTapped: kb.finish() }
    }

    // Candidate strip.
    Item {
        y: 222
        width: parent.width
        height: 70
        Rectangle { anchors.fill: parent; color: "#111111" }
        ListView {
            id: candidateList
            objectName: "zhuyinCandidates"
            anchors.fill: parent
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
            anchors.centerIn: parent
            visible: candidateList.count === 0
            text: (kb.dictionaryMissing ? PmText.t("Dictionary unavailable") : kb.pinyin.length ? "…" : "") + pmLang
            color: "#989898"
            font.family: kb.fontFamily
            font.pixelSize: 20
        }
    }

    // Keys: Taiwan's standard layout, then 日本語 / first tone (一聲) / backspace.
    Column {
        id: keys
        y: 296
        width: parent.width
        readonly property real keyHeight: Math.floor((kb.height - y) / 5)
        Repeater {
            model: Zhuyin.ROWS
            Row {
                property var symbols: modelData
                anchors.horizontalCenter: parent.horizontalCenter
                Repeater {
                    model: symbols
                    ZhuyinKey {
                        width: Math.floor(kb.width / 11)
                        height: keys.keyHeight
                        label: modelData
                        labelSize: Zhuyin.kind(modelData) === "tone" ? 34 : 30
                        onTapped: kb.type(modelData)
                    }
                }
            }
        }
        Row {
            ZhuyinKey { objectName: "zhuyinSony"; width: Math.floor(kb.width * 0.25); height: keys.keyHeight; label: "日本語"; labelSize: 22; onTapped: { if (kb.composing.length) kb.commitFirst(); kb.sonyKeyboard(kb.text) } }
            ZhuyinKey { objectName: "zhuyinTone1"; width: kb.width - 2 * Math.floor(kb.width * 0.25); height: keys.keyHeight; label: "一聲"; labelSize: 22; onTapped: kb.type("ˉ") }
            ZhuyinKey { objectName: "zhuyinBackspace"; width: Math.floor(kb.width * 0.25); height: keys.keyHeight; glyph: "backspace"; onTapped: kb.backspace() }
        }
    }
}
