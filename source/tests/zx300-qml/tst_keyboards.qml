import QtQuick 2.3
import QtTest 1.0
import "search/Keyboards.js" as Kb
import "i18n/Tr.js" as Tr

// r42: Sony's text popup (0x5f1db4) and Text Input screen (0x657078) with their ZX300 edits, as
// prepare-keyboards.py writes them, with a stand-in for Sony's input proxy that records the calls
// Sony's popup makes (its plugins are not loaded here): the keyboards checked in Settings, the
// keyboard used last, the globe, Zhuyin in Sony's field, the Latin and number fields, and the
// Text Input screen's checkboxes. Needs QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1.
Item {
    id: root
    width: 480
    height: 800
    property var viewstyle: ({
        textsize: {LL: 36, L: 26, M: 24, S: 22, SS: 20, SSS: 18},
        textcolor: {L1: "#ffffff", L2: "#989898", L3: "#666666", D1: "#212121", Y1: "#c0a565"},
        bgcolor: {L1: "#ffffff", D1: "#000000", V1: "#000000"},
        empty_string: "", font_family: ""})

    Item { id: host; anchors.fill: parent }
    Loader { id: screenLoader; anchors.fill: parent }
    // Sony's Text Input model (its C++ IMESettingModel: label, item_id, isChecked)
    ListModel {
        id: imeModel
        ListElement { label: "990001"; item_id: 0; isChecked: false }
        ListElement { label: "990002"; item_id: 1; isChecked: true }
        ListElement { label: "990003"; item_id: 2; isChecked: false }
        ListElement { label: "990004"; item_id: 3; isChecked: false }
    }
    // Sony's view model: keyboardChanged(item_id) chooses that keyboard.
    function sonyChoose(id) {
        for (var i = 0; i < imeModel.count; i++) imeModel.setProperty(i, "isChecked", imeModel.get(i).item_id === id)
    }

    TestCase {
        name: "Keyboards"
        when: windowShown
        readonly property string dir: "file:///tmp/patchman-keyboards-test"
        property var popup: null
        property var oks: []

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
        // (ended by Keyboards.js's "." line: Qt's PUT here does not shorten a longer file)
        function settings(list, last) {
            writeFile(dir + "-list.txt", (list || "") + ".\n")
            writeFile(dir + "-last.txt", (last || "") + ".\n")
        }
        // Sony's popup as a caller opens it: made with its properties, then given its title.
        function open(props) {
            var c = Qt.createComponent("framework/ImePanelPopup.qml")
            compare(c.status, Component.Ready, c.errorString())
            var p = c.createObject(host, props || {imeType: "", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true})
            verify(p !== null)
            popup = p
            var pk = keyboards()
            verify(pk !== null, "the popup loads PopupKeyboards.qml")
            pk.listUrl = dir + "-list.txt"
            pk.lastUrl = dir + "-last.txt"
            p.okButtonClicked.connect(function (value) { oks.push(value) })
            p.inputTitle = "Search"
            tryCompare(pk, "decided", true, 2000)
            return p
        }
        function keyboards() { return findChild(popup, "patchmanKeyboards") }
        function proxy() {
            for (var i = 0; i < popup.resources.length; i++)
                if (popup.resources[i].calls !== undefined) return popup.resources[i]
            return null
        }
        function field() {
            function walk(item) {
                for (var i = 0; i < item.children.length; i++) {
                    var c = item.children[i]
                    if (c.cursorPosition !== undefined && c.maximumLength !== undefined) return c
                    var f = walk(c)
                    if (f) return f
                }
                return null
            }
            return walk(popup)
        }
        function sonyGlobe() { return findChild(popup, "patchmanGlobe") }
        function zhuyin() { return keyboards().zhuyin }
        function opens() {
            return proxy().calls.filter(function (c) { return c.indexOf("open ") === 0 }).map(function (c) { return c.slice(5) })
        }
        function init() {
            Kb.forceChinese(true)
            Tr.force("zh_TW")
            settings("", "")
            oks = []
        }
        function cleanup() {
            if (popup) popup.destroy()
            popup = null
            wait(20)
            screenLoader.source = ""
            Kb.forceChinese(-1)
            Tr.force("")
        }

        // ---- the popup ---------------------------------------------------------------

        function test_without_settings_sony_as_before() {
            open({imeType: "ChineseCangjie", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true})
            compare(opens(), ["libCangjieSwkb.so"])
            compare(proxy().inputPanel.lib, "libCangjieSwkb.so")
            compare(zhuyin(), null)
            verify(!sonyGlobe().visible)
        }
        // Owner's report (Japanese UI, keyboards.txt "English, Zhuyin", no keyboard-last.txt): the list
        // applies in every language, and the globe shows with two keyboards.
        function test_japanese_ui_list_applies() {
            Kb.forceChinese(false)
            Tr.force("ja")
            settings("English\nZhuyin\n")                            // no keyboard used yet
            open()
            compare(keyboards().current, "English")                  // the first, none used yet
            compare(opens(), ["libsw12keyboardplugin.so"])
            verify(sonyGlobe().visible)
            mouseClick(sonyGlobe())
            compare(keyboards().current, "Zhuyin")
            verify(zhuyin().visible && sonyGlobe().visible)
            mouseClick(sonyGlobe())
            compare(keyboards().current, "English")
        }
        function test_english_ui_japanese_reachable() {
            Kb.forceChinese(false)
            Tr.force("en")
            settings("Japanese\nZhuyin\n", "Zhuyin\n")
            open()
            compare(keyboards().current, "Zhuyin")
            mouseClick(sonyGlobe())
            compare(keyboards().current, "Japanese")                 // Sony's 12-key kana
            compare(popup.imeType, "Japanese")
            compare(opens(), ["libsw12keyboardplugin.so"])
            verify(sonyGlobe().visible)
        }
        function test_only_zhuyin() {
            settings("Zhuyin\n")
            open({imeType: "ChineseCangjie", initInputContent: "abc", inputMaxLength: 64, hasVolumeBar: true})
            verify(zhuyin() !== null && zhuyin().visible)
            compare(opens(), [])                                     // Sony's plugin is never loaded
            verify(proxy().calls.indexOf("close") >= 0)              // and any loaded before is closed
            compare(zhuyin().target, field())
            verify(!sonyGlobe().visible)
            verify(!zhuyin().globeVisible)                           // one keyboard: no globe
            // where Sony's keyboards go: under Cancel / OK (y 335) to the navigation bar (728)
            compare(zhuyin().y, 82 + 88 + 105 + 60)
            compare(zhuyin().y + zhuyin().height, 800 - 72)
            // typing goes into Sony's field, after its text
            field().cursorPosition = 3
            zhuyin().setLayout("english")
            zhuyin().typeText("d")
            compare(field().text, "abcd")
        }
        function test_ok_takes_the_syllable() {
            settings("Zhuyin\n")
            open({imeType: "", initInputContent: "周", inputMaxLength: 64, hasVolumeBar: true})
            field().cursorPosition = 1
            var z = zhuyin()
            z.type("ㄐ"); z.type("ㄧ"); z.type("ㄝ")
            z.candidates = ["杰", "傑"]
            z.candidatesFor = z.query
            var buttons = []
            for (var i = 0; i < popup.children.length; i++)
                if (popup.children[i].pressedComponent !== undefined) buttons.push(popup.children[i])
            compare(buttons.length, 2)
            var ok = buttons[0].x > buttons[1].x ? buttons[0] : buttons[1]
            mouseClick(ok)                                           // Sony's OK: pressed, then clicked
            compare(oks, ["周杰"])
        }
        function test_globe_cycles_and_text_stays() {
            settings("ChineseCangjie\nJapanese\nZhuyin\n", "Japanese\n")
            open({imeType: "ChinesePinyin", initInputContent: "A", inputMaxLength: 64, hasVolumeBar: true})
            compare(opens(), ["libsw12keyboardplugin.so"])            // the keyboard used last
            compare(keyboards().current, "Japanese")
            var g = sonyGlobe()
            verify(g.visible)
            // Sony's navigation bar's fourth slot, under the keyboard: x 360-480, y 728-800
            var at = g.mapToItem(popup, 0, 0)
            compare(at.y, 728)
            compare(g.height, 72)
            compare(at.x, 360)
            compare(g.width, 120)
            // drawn as Sony's navigation icons: a 120 x 72 image, centred; pressed while held
            var normal = findChild(g, "patchmanGlobeNormal"), pressed = findChild(g, "patchmanGlobePressed")
            compare(normal.status, Image.Ready)
            compare(pressed.status, Image.Ready)
            compare(normal.sourceSize.width, 120)
            compare(normal.sourceSize.height, 72)
            verify(normal.visible && !pressed.visible)
            mouseClick(g)                                            // Japanese -> Zhuyin
            compare(keyboards().current, "Zhuyin")
            verify(zhuyin().visible)
            verify(g.visible)                                        // the same globe, the same place
            verify(!findChild(zhuyin(), "zhuyinGlobe").visible)      // (not the Zhuyin keyboard's own)
            compare(g.mapToItem(popup, 0, 0).y, 728)
            compare(proxy().inputPanel, null)                        // Sony's panel went
            compare(proxy().calls[proxy().calls.length - 1], "close")
            tryVerify(function () { return Kb.parse(readFile(dir + "-last.txt")).join(",") === "Zhuyin" }, 2000, "last keyboard saved")
            field().cursorPosition = 1
            zhuyin().setLayout("english")
            zhuyin().typeText("b")
            compare(field().text, "Ab")
            mouseClick(g)                                            // Zhuyin -> Changjie (wraps)
            compare(keyboards().current, "ChineseCangjie")
            verify(!zhuyin().visible)
            compare(opens(), ["libsw12keyboardplugin.so", "libCangjieSwkb.so"])
            compare(proxy().inputPanel.lib, "libCangjieSwkb.so")
            compare(popup.inputPanelImh, Qt.ImhNone)                 // the field's own hints, not English's
            compare(field().text, "Ab")
            mouseClick(g)                                            // Changjie -> Japanese
            compare(keyboards().current, "Japanese")
            compare(proxy().inputPanel.lib, "libsw12keyboardplugin.so")
            tryVerify(function () { return Kb.parse(readFile(dir + "-last.txt")).join(",") === "Japanese" }, 2000)
            mousePress(g)                                            // held: Sony's pressed look
            verify(pressed.visible && !normal.visible)
            mouseRelease(g)
            verify(normal.visible && !pressed.visible)
        }
        // Held, the globe opens the keyboards checked as Sony's option menu with radio dots (owner's request).
        function test_globe_held_lists_keyboards() {
            settings("ChineseCangjie\nJapanese\nZhuyin\n", "Japanese\n")
            open({imeType: "ChinesePinyin", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true})
            var g = sonyGlobe()
            var picker = findChild(popup, "patchmanKeyboardPicker")
            verify(picker !== null && !picker.visible)
            mousePress(g)
            wait(250)
            verify(!picker.visible, "not before half a second")
            wait(450)
            verify(picker.visible, "held: the list")
            compare(keyboards().current, "Japanese", "holding alone changes nothing")
            // Sony's option menu: 349 px wide, 88 px rows and 1 px separators in a 5 px frame, 90 px above
            // the bottom and 24 px from the right
            compare(picker.width, 349)
            compare(picker.height, 3 * 89 - 1 + 10)
            var at = picker.mapToItem(popup, 0, 0)
            compare(at.x + picker.width, popup.width - 24)
            compare(at.y + picker.height, popup.height - 90)
            var rowC = findChild(picker, "patchmanKeyboardPick_ChineseCangjie")
            var rowJ = findChild(picker, "patchmanKeyboardPick_Japanese")
            var rowZ = findChild(picker, "patchmanKeyboardPick_Zhuyin")
            verify(rowC && rowJ && rowZ)
            verify(rowC.mapToItem(picker, 0, 0).y < rowJ.mapToItem(picker, 0, 0).y, "in the list's order")
            verify(rowJ.mapToItem(picker, 0, 0).y < rowZ.mapToItem(picker, 0, 0).y)
            compare(findChild(rowZ, "patchmanKeyboardPickName").text, "注音")
            compare(findChild(rowJ, "patchmanKeyboardPickDot").source, "qrc:/btn_radio_on_normal_88.png")
            compare(findChild(rowZ, "patchmanKeyboardPickDot").source, "qrc:/btn_radio_off_normal_88.png")
            compare(findChild(rowC, "patchmanKeyboardPickDot").source, "qrc:/btn_radio_off_normal_88.png")
            // still held: slide onto Zhuyin (pressed look) and let go
            var p = rowZ.mapToItem(g, rowZ.width / 2, 44)
            mouseMove(g, p.x, p.y, -1, Qt.LeftButton)
            compare(findChild(rowZ, "patchmanKeyboardPickDot").source, "qrc:/btn_radio_off_pressed_88.png")
            mouseRelease(g, p.x, p.y)
            verify(!picker.visible)
            compare(keyboards().current, "Zhuyin")
            verify(zhuyin().visible)
            tryVerify(function () { return Kb.parse(readFile(dir + "-last.txt")).join(",") === "Zhuyin" }, 2000, "last keyboard saved")
            // held and let go on the globe: the list stays for a tap
            mousePress(g)
            wait(700)
            mouseRelease(g)
            verify(picker.visible)
            compare(keyboards().current, "Zhuyin")
            compare(findChild(findChild(picker, "patchmanKeyboardPick_Zhuyin"), "patchmanKeyboardPickDot").source, "qrc:/btn_radio_on_normal_88.png")
            mouseClick(findChild(picker, "patchmanKeyboardPick_ChineseCangjie"))
            verify(!picker.visible)
            compare(keyboards().current, "ChineseCangjie")
            compare(proxy().inputPanel.lib, "libCangjieSwkb.so")
            // a touch outside closes it and changes nothing; a tap on the globe closes it too
            mousePress(g)
            wait(700)
            mouseRelease(g)
            verify(picker.visible)
            mouseClick(popup, 40, 400)
            verify(!picker.visible)
            compare(keyboards().current, "ChineseCangjie")
            mousePress(g)
            wait(700)
            mouseRelease(g)
            mouseClick(g)
            verify(!picker.visible)
            compare(keyboards().current, "ChineseCangjie")
            // a quick tap still goes to the next keyboard
            mouseClick(g)
            compare(keyboards().current, "Japanese")
            verify(!picker.visible)
        }
        // r42 (crash, owner's report: 注音 → globe → English, SIGSEGV): Sony's keyboard plugins keep the
        // focused object; a plugin is never loaded or left while the field has the focus (it would keep
        // the field, deleted with the popup), and the field has the focus again after every switch
        function test_switch_never_leaves_the_field_with_a_plugin() {
            settings("English\nJapanese\nZhuyin\n", "Zhuyin\n")
            open({imeType: "", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true})
            compare(keyboards().current, "Zhuyin")
            var px = proxy()
            px.watched = field()
            px.focusAtSwitch = []
            tryVerify(function () { return field().activeFocus }, 1000, "the field has the focus")
            var order = ["English", "Japanese", "Zhuyin", "English"]
            for (var i = 0; i < order.length; i++) {
                mouseClick(sonyGlobe())
                compare(keyboards().current, order[i])
                verify(field().activeFocus, order[i] + ": the field has the focus again")
            }
            compare(px.focusAtSwitch.length, order.length, "each switch leaves the plugin first: " + JSON.stringify(px.focusAtSwitch))
            compare(px.focusAtSwitch.indexOf(true), -1, "never with the field focused: " + JSON.stringify(px.focusAtSwitch))
            compare(px.openedOverOpen, 0, "never loaded over another")
            // the field types again after the switches
            verify(field().enabled)
        }
        function test_last_used_opens_first() {
            settings("ChineseCangjie\nZhuyin\n", "Zhuyin\n")
            open()
            compare(keyboards().current, "Zhuyin")
            verify(zhuyin().visible)
            verify(sonyGlobe().visible)
            popup.destroy()
            wait(20)        // Sony's popups take the focus back from each other: one at a time, as on the player
            settings("ChineseCangjie\nZhuyin\n", "English\n")             // no longer checked: the first
            open()
            compare(keyboards().current, "ChineseCangjie")
            compare(opens(), ["libCangjieSwkb.so"])
        }
        function test_english_keyboard_hints_do_not_stay() {
            settings("English\nJapanese\n", "English\n")
            open()
            compare(popup.inputPanelImh, Qt.ImhDigitsOnly | Qt.ImhLatinOnly | Qt.ImhPreferLatin)   // Sony's English
            mouseClick(sonyGlobe())
            compare(keyboards().current, "Japanese")
            compare(popup.inputPanelImh, Qt.ImhNone)
            compare(opens(), ["libsw12keyboardplugin.so", "libsw12keyboardplugin.so"])
        }
        // Passwords and other Latin-only fields: Zhuyin's English layout, no globe.
        function test_latin_field() {
            settings("ChineseCangjie\nZhuyin\n", "ChineseCangjie\n")
            open({imeType: "English", inputPanelImh: Qt.ImhLatinOnly | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText,
                  initInputContent: "", inputMaxLength: 63, hasVolumeBar: true})
            verify(zhuyin().visible)
            compare(zhuyin().layout, "english")
            verify(!zhuyin().allowZhuyin)
            verify(!zhuyin().globeVisible)
            verify(!sonyGlobe().visible)
            compare(opens(), [])
            zhuyin().setLayout("zhuyin")                             // no Zhuyin in this field
            compare(zhuyin().layout, "english")
        }
        function test_latin_field_without_zhuyin() {
            settings("ChineseCangjie\nJapanese\n", "ChineseCangjie\n")
            open({imeType: "English", inputPanelImh: Qt.ImhLatinOnly, initInputContent: "", inputMaxLength: 63, hasVolumeBar: true})
            compare(opens(), ["libsw12keyboardplugin.so"])            // Sony's English, as the field asks
            verify(!sonyGlobe().visible)
            compare(zhuyin(), null)
        }
        function test_number_field() {
            settings("Zhuyin\nJapanese\n", "Japanese\n")
            open({imeType: "", inputPanelImh: Qt.ImhDigitsOnly, initInputContent: "", inputMaxLength: 8, hasVolumeBar: true})
            verify(zhuyin().visible)
            compare(zhuyin().layout, "symbols")
            verify(!zhuyin().allowLetters)
            verify(!zhuyin().globeVisible)
        }
        // A caller that gives the title as the popup is made: whichever of Sony's keyboard and
        // PopupKeyboards comes first, the keyboard used last is the one shown.
        function test_title_at_creation() {
            settings("Zhuyin\nJapanese\n", "Zhuyin\n")
            var c = Qt.createComponent("framework/ImePanelPopup.qml")
            popup = c.createObject(host, {imeType: "", initInputContent: "x", inputMaxLength: 64, hasVolumeBar: true, inputTitle: "Name"})
            var pk = keyboards()
            if (!pk.decided && pk.listUrl !== dir + "-list.txt") {
                pk.reader = null                                     // (reading the player's path: read ours)
                pk.listUrl = dir + "-list.txt"
                pk.lastUrl = dir + "-last.txt"
                pk.readSettings()
            }
            tryCompare(pk, "decided", true, 2000)
            verify(pk.started)
            compare(pk.current, "Zhuyin")
            verify(zhuyin().visible)
            compare(proxy().inputPanel, null)                        // Sony's panel, if it was made, went
            verify(sonyGlobe().visible)
        }
        // Sony's own fields show Sony's navigation bar: the globe takes the place of its fourth button
        // (Sony's option menu), which is hidden; with one keyboard, Sony's bar is as Sony makes it.
        function test_globe_in_place_of_sony_option_button() {
            settings("Japanese\nZhuyin\n", "Japanese\n")
            open({imeType: "", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true,
                  navigation: {BackButton: {Visible: true}, OptionButton: {Visible: true}}})
            var option = findChild(popup, "OptionButton")
            verify(!option.visible, "Sony's option button gives way")
            verify(findChild(popup, "BackButton").visible, "Sony's back button stays")
            var g = sonyGlobe()
            verify(g.visible)
            compare(g.mapToItem(popup, 0, 0).x, option.mapToItem(popup, 0, 0).x)
            compare(g.mapToItem(popup, 0, 0).y, option.mapToItem(popup, 0, 0).y)
            popup.destroy()
            wait(20)
            settings("Japanese\n", "Japanese\n")
            open({imeType: "", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true,
                  navigation: {BackButton: {Visible: true}, OptionButton: {Visible: true}}})
            verify(!sonyGlobe().visible, "one keyboard: no globe")
            verify(findChild(popup, "OptionButton").visible, "and Sony's option button as Sony shows it")
        }
        function test_globe_with_bar_hidden() {
            settings("Japanese\nZhuyin\n", "Japanese\n")
            var c = Qt.createComponent("framework/ImePanelPopup.qml")
            popup = c.createObject(host, {imeType: "", initInputContent: "", inputMaxLength: 64, hasVolumeBar: true,
                                          navigation: {OptionButton: {Visible: true}}})
            for (var i = 0; i < popup.children.length; i++)                 // as ListSearch and MusicPanel do
                if ("properties" in popup.children[i]) popup.children[i].visible = false
            var pk = keyboards()
            pk.listUrl = dir + "-list.txt"
            pk.lastUrl = dir + "-last.txt"
            popup.inputTitle = "検索"
            tryCompare(pk, "decided", true, 2000)
            compare(sonyGlobe().mapToItem(popup, 0, 0).y, 728)
            compare(sonyGlobe().mapToItem(popup, 0, 0).x, 360)
        }
        function test_navigation_bar_and_title_untouched() {
            settings("Zhuyin\nJapanese\n", "Zhuyin\n")
            open()
            verify(findChild(popup, "stubNavigationBar") !== null)
            verify(popup.hasLoaded)
            // the popup's own parts are Sony's: the Loader is its one addition, above them
            var pk = keyboards()
            compare(pk.parent.z, 2)
            compare(pk.width, 480)
            compare(pk.height, 800)
        }

        // ---- Settings > Device Settings > Text Input -------------------------------------

        function screenWith(file) {
            if (file !== undefined) writeFile(dir + "-list.txt", file + ".\n")
            screenLoader.source = ""
            screenLoader.source = "framework/IMESetting.qml"
            compare(screenLoader.status, Loader.Ready, "IMESetting.qml loads")
            var s = screenLoader.item
            s.keyboardListModel = imeModel
            s.keyboardChanged.connect(root.sonyChoose)
            var c = findChild(s, "patchmanKeyboardChoices")
            verify(c !== null, "the screen loads KeyboardChoices.qml")
            c.url = dir + "-list.txt"
            c.read()
            return c
        }
        function rows(c) {
            var out = []
            for (var i = 0; i < c.children.length; i++)
                if (c.children[i].title !== undefined) out.push(c.children[i])
            return out
        }
        function checks(c) {
            return rows(c).map(function (r) { return r.checked ? 1 : 0 }).join("")
        }
        function test_settings_checkboxes() {
            sonyChoose(1)                                            // Sony: Japanese
            var c = screenWith("")
            var s = screenLoader.item
            var list = null
            for (var i = 0; i < s.children.length; i++)
                if (s.children[i].model === imeModel) list = s.children[i]
            verify(list !== null && !list.visible, "Sony's radio list is hidden")
            compare(c.y, list.y)
            var r = rows(c)
            compare(r.length, 5)                                     // Sony's four, then Zhuyin
            compare(r[0].title, "990001")                            // Sony's names (its translation)
            compare(r[4].title, "注音")
            tryCompare(c, "checkedIds", ["Japanese"])                 // no file: Sony's choice
            compare(checks(c), "01000")
            verify(c.y + c.height <= 800 - 54 - 72, "fits above the navigation bar")
        }
        function test_settings_multi_select() {
            sonyChoose(1)
            var c = screenWith("")
            var r = rows(c)
            tryCompare(c, "checkedIds", ["Japanese"])
            r[4].clicked()                                           // + Zhuyin
            compare(checks(c), "01001")
            tryVerify(function () { return Kb.parse(readFile(dir + "-list.txt")).join(",") === "Japanese,Zhuyin" }, 2000)
            r[3].clicked()                                           // + Changjie (in the list's order)
            compare(checks(c), "01011")
            tryVerify(function () { return Kb.parse(readFile(dir + "-list.txt")).join(",") === "Japanese,ChineseCangjie,Zhuyin" }, 2000)
            compare(imeModel.get(1).isChecked, true)                 // Sony's choice still checked: kept
            r[1].clicked()                                           // - Japanese, Sony's choice
            compare(checks(c), "00011")
            compare(imeModel.get(3).isChecked, true)                 // Sony now uses Changjie
            r[3].clicked()                                           // - Changjie: only Zhuyin
            compare(checks(c), "00001")
            compare(imeModel.get(3).isChecked, true)                 // Sony's own choice left as it is
            r[4].clicked()                                           // the last one stays
            compare(checks(c), "00001")
            tryVerify(function () { return Kb.parse(readFile(dir + "-list.txt")).join(",") === "Zhuyin" }, 2000)
        }
        function test_settings_persist() {
            sonyChoose(3)
            var c = screenWith("ChineseCangjie\nZhuyin\n")
            tryCompare(c, "checkedIds", ["ChineseCangjie", "Zhuyin"])
            compare(checks(c), "00011")
            c = screenWith("Bogus\n")                                // nothing known: Sony's choice
            tryCompare(c, "checkedIds", ["ChineseCangjie"])
        }
        // No Sony model (outside Sony's Chinese languages) or an empty one: the same list.
        function test_settings_without_sony_model() {
            var empty = Qt.createQmlObject("import QtQuick 2.3; ListModel {}", root)
            screenLoader.source = ""
            screenLoader.source = "framework/IMESetting.qml"
            var s = screenLoader.item
            s.keyboardListModel = empty
            var calls = 0
            s.keyboardChanged.connect(function () { calls++ })
            var c = findChild(s, "patchmanKeyboardChoices")
            writeFile(dir + "-list.txt", ".\n")
            c.url = dir + "-list.txt"
            c.read()
            compare(rows(c).length, 5)
            tryCompare(c, "checkedIds", ["Japanese"])                 // no file, no Sony choice: Sony's 12-key
            rows(c)[0].clicked()
            rows(c)[1].clicked()                                     // English only
            compare(checks(c), "10000")
            tryVerify(function () { return Kb.parse(readFile(dir + "-list.txt")).join(",") === "English" }, 2000)
            compare(calls, 0)                                        // nothing of Sony's to keep in step
            empty.destroy()
        }
        // Device Settings (0x65ad72): the Text Input row in every language; without Sony's screen
        // (isAvailableIME false) it opens Patchman's page, and Sony's Back closes it.
        function test_device_settings_row() {
            Kb.forceChinese(false)
            Tr.force("ja")
            settings("English\nZhuyin\n")
            screenLoader.source = ""
            screenLoader.source = "framework/DeviceSetting.qml"
            compare(screenLoader.status, Loader.Ready, "DeviceSetting.qml loads")
            var s = screenLoader.item
            s.isNotSettingForDac = true
            s.is_not_setting_for_bt_receiver = true
            s.isAvailableIME = false
            s.selectedIMEName = ""
            var row = null
            function walk(item) {
                for (var i = 0; i < item.children.length && !row; i++) {
                    if (item.children[i].title === "990000") row = item.children[i]
                    else walk(item.children[i])
                }
            }
            walk(s)
            verify(row !== null, "Text Input row")
            verify(row.visible, "shown outside Sony's Chinese languages")
            var names = findChild(s, "patchmanKeyboardNames")
            names.url = dir + "-list.txt"
            names.read()
            tryCompare(row, "description", "990001、注音")              // (no Sony translation here: its id)
            var opened = 0
            s.imeSettingClicked.connect(function () { opened++ })
            row.clicked()
            compare(opened, 0)
            var page = findChild(s, "patchmanKeyboardPage")
            verify(page !== null && page.visible, "Patchman's Text Input page")
            var c = findChild(page, "patchmanKeyboardChoices")
            compare(rows(c).length, 5)
            verify(s.closePeqPanel(), "Back closes the page")
            wait(20)
            compare(findChild(s, "patchmanKeyboardPage"), null)
            verify(!s.closePeqPanel(), "then Back is Sony's")
            s.isAvailableIME = true                                  // Sony's Chinese languages: Sony's screen
            row.clicked()
            compare(opened, 1)
            compare(findChild(s, "patchmanKeyboardPage"), null)
            s.isNotSettingForDac = false
            verify(!row.visible, "hidden for the DAC, as Sony does")
        }
        // r45 (owner's request): Device Settings' "Buttons Locked by HOLD" row (ui/settings/HoldKeys.qml)
        // under Sony's HOLD row: it names the choice, opens its page (four radio rows), saves a choice
        // to hold-keys.txt and reads it back (its first line), and Sony's Back closes the page.
        function test_device_settings_hold_row() {
            Kb.forceChinese(false)
            Tr.force("ja")
            screenLoader.source = ""
            screenLoader.source = "framework/DeviceSetting.qml"
            compare(screenLoader.status, Loader.Ready, "DeviceSetting.qml loads")
            var s = screenLoader.item
            s.is_available_hw_hold_sw = true
            var hold = findChild(s, "patchmanHoldKeys")
            verify(hold !== null, "the HOLD row's file loads")
            hold.url = dir + "-hold.txt"
            writeFile(dir + "-hold.txt", "volumes\n")
            hold.read()
            var row = findChild(s, "patchmanHoldKeysRow")
            compare(row.title, "HOLDでロックするボタン")
            tryCompare(row, "description", "音量ボタン")
            verify(hold.parent.visible, "shown with Sony's HOLD row")
            // under Sony's HOLD row (the next row of its column)
            var col = hold.parent.parent, at = -1
            for (var i = 0; i < col.children.length; i++) if (col.children[i] === hold.parent) at = i
            compare(col.children[at - 1].title, "010027")
            row.clicked()
            var page = findChild(s, "patchmanHoldKeysPage")
            verify(page !== null && page.visible, "the page")
            compare(findChild(page, "patchmanHoldKeysTitle").titleText, "HOLDでロックするボタン")
            compare(findChild(page, "patchmanHoldKeysCategory").text, "HOLD中にロックする")
            compare(findChild(page, "patchmanListEdges").list, findChild(page, "patchmanHoldKeysList"))
            var titles = [], chosen = []
            for (i = 0; i < 4; i++) {
                var c = findChild(page, "holdChoice" + i)
                titles.push(c.title)
                chosen.push(c.chosen)
            }
            compare(titles, ["すべて", "音量ボタン", "再生操作ボタン", "タッチパネルのみ"])
            compare(chosen, [false, true, false, false])
            compare(findChild(page, "holdChoice3").value, "すべてのボタンが使えます")
            // r45: Touch Screen Only with Sony's touch setting off says it locks nothing
            s.isDisableScreenTouchDuringHold = false
            findChild(page, "holdChoice3").tapped()                  // Touch Screen Only
            tryCompare(hold, "selected", "touch")
            compare(readFile(dir + "-hold.txt").split("\n")[0], "touch")
            verify(findChild(page, "patchmanHoldKeysMessage").text.indexOf("何もロックしません") >= 0)
            s.isDisableScreenTouchDuringHold = true
            verify(findChild(page, "patchmanHoldKeysMessage").text.indexOf("電源メニュー") >= 0)
            findChild(page, "holdChoice2").tapped()                  // Play Controls
            tryCompare(hold, "selected", "play")
            compare(readFile(dir + "-hold.txt").split("\n")[0], "play")
            verify(findChild(page, "holdChoice2").chosen)
            verify(findChild(page, "patchmanHoldKeysMessage").text.indexOf("電源メニュー") >= 0)
            findChild(page, "holdChoice0").tapped()                  // All, over the longer "play" line
            tryCompare(hold, "selected", "all")
            compare(readFile(dir + "-hold.txt").split("\n")[0], "all")
            verify(s.closePeqPanel(), "Back closes the page")
            wait(20)
            compare(findChild(s, "patchmanHoldKeysPage"), null)
            verify(!s.closePeqPanel(), "then Back is Sony's")
            compare(row.description, "すべて")
            writeFile(dir + "-hold.txt", "touch\n")
            Tr.force("en")
            hold.read()
            tryCompare(row, "description", "Touch Screen Only")
            writeFile(dir + "-hold.txt", "both\n")                  // r45's first builds: now All
            hold.read()
            tryCompare(row, "description", "All")
            hold.url = dir + "-missing.txt"
            hold.read()
            tryCompare(hold, "selected", "all")                      // no file: Sony's HOLD
            s.is_available_hw_hold_sw = false
            verify(!hold.parent.visible, "hidden where Sony hides its HOLD row")
        }
        function test_keyboard_names() {
            var comp = Qt.createComponent("search/KeyboardNames.qml")
            var n = comp.createObject(root, {url: dir + "-list.txt"})
            writeFile(dir + "-list.txt", "Zhuyin\nChineseCangjie\n.\n")
            n.read()
            tryCompare(n, "names", "注音、990004")                    // Sony's names come from its translation
            Tr.force("en")                                           // (Simplified Chinese: Tr's English)
            n.read()
            wait(50)
            compare(n.names, "注音、990004")                          // Chinese in Sony's Chinese languages
            Kb.forceChinese(false)
            Tr.force("ja")
            n.read()
            tryCompare(n, "names", "注音、990004")                    // every language (owner's report)
            writeFile(dir + "-list.txt", ".\n")
            n.read()
            tryCompare(n, "names", "")                               // no list: Sony's own description
            n.destroy()
        }
        function test_ids_and_hints() {
            compare(Kb.idForLabel("990004", 3), "ChineseCangjie")
            compare(Kb.idForLabel("Something", 7), "item:7")
            compare(Kb.next(["A", "B", "C"], "C"), "A")
            compare(Kb.next(["A", "B"], "X"), "A")
            compare(Kb.layoutFor(Qt.ImhNone), "zhuyin")
            compare(Kb.layoutFor(Qt.ImhDigitsOnly | Qt.ImhLatinOnly | Qt.ImhPreferLatin), "english")
            compare(Kb.layoutFor(Qt.ImhDigitsOnly), "symbols")
            compare(Kb.layoutFor(Qt.ImhPreferLatin), "english")
            verify(!Kb.latinField(Qt.ImhPreferLatin))
            verify(Kb.latinField(Qt.ImhSensitiveData))
            compare(Kb.parse(" Zhuyin \n\nJapanese\nZhuyin\n"), ["Zhuyin", "Japanese"])
            compare(Kb.parse(Kb.serialize(["Zhuyin"]) + "nese\nChineseCangjie\n.\n"), ["Zhuyin"])   // written over a longer list
            Kb.forceChinese(false)
            Tr.force("en")
            compare(Kb.name("Zhuyin"), "Zhuyin")
            Tr.force("ja")
            compare(Kb.name("Zhuyin"), "注音")
            compare(Kb.names(["Zhuyin", "Zhuyin"]), "注音、注音")
        }
    }
}
