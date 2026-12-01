import QtQuick 2.3
import QtTest 1.0
import "nfc"
import "i18n/Tr.js" as Tr

// Host test for the ZX300 card-emulator UI (r43, ui/nfc): the panel, built from Sony's parts
// (ScreenTitleArea, SCmnLabel, 84 px list rows), reflects the helper's state (NfcState reads a JSON),
// lists the cards, shows which is emulating, and a tap writes a command. Run from the fixture
// prepare-nfc.py writes, with QML_XHR_ALLOW_FILE_READ/WRITE=1 (Qt 5.15).
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ LL: 36, L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464", Y1: "#ffd200", R1: "#ff6464" })
        property var bgcolor: ({ D1: "#000000" })
    }

    function put(name, text) {
        var x = new XMLHttpRequest()
        x.open("PUT", dir + name)
        x.send(text)
    }
    function get(name) {
        var x = new XMLHttpRequest()
        x.open("GET", dir + name + "?r=" + Date.now(), false)
        x.send()
        return x.responseText || ""
    }
    function find(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (var i = 0; i < item.children.length; i++) {
            var r = find(item.children[i], name)
            if (r) return r
        }
        return null
    }
    function findAll(item, name, out) {
        out = out || []
        if (!item) return out
        if (item.objectName === name) out.push(item)
        for (var i = 0; i < item.children.length; i++) findAll(item.children[i], name, out)
        return out
    }

    // Sony's Settings screen as the NFC-off panel finds it among the page's ancestors (649c14:
    // `signal nfcOnOffToggled()`, `property bool isNfcOn`); `settingsLike` false hides it
    Item {
        id: settingsScreen
        anchors.fill: parent
        signal nfcOnOffToggled()
        property bool isNfcOn: false
        property int toggles: 0
        onNfcOnOffToggled: toggles++
        Loader {
            id: loader
            anchors.fill: parent
            source: "nfc/NfcPanel.qml"
        onLoaded: {
            var s = find(item, "patchmanNfcState")
            s.stateUrl = root.dir + "state.json"
            s.commandUrl = root.dir + "cmd"
            s.interval = 50
        }
        }
    }

    TestCase {
        name: "nfc"
        when: windowShown

        function state() { return find(loader.item, "patchmanNfcState") }
        function title() { return find(loader.item, "patchmanNfcTitle").titleText }
        function statusText() { return find(loader.item, "patchmanNfcStatus").text }

        function initTestCase() {
            compare(get("cmd.0"), "refresh")     // the panel asks for the card list when it opens
        }

        function init() {
            Tr.force("")
            root.viewstyle.empty_string = ""
            put("state.json", "")
            for (var i = 0; i < 8; i++) put("cmd." + i, "")
            state().installed = false
            state().phase = "off"
            state().cards = []
            state().activeCard = ""
        }

        function load_state(json, countWanted) {
            put("state.json", json)
            for (var i = 0; i < 40 && !(state().installed && state().cards.length === countWanted); i++) {
                state().poll()
                wait(25)
            }
            verify(state().installed && state().cards.length === countWanted)
        }
        function lastCmd() {
            var cmd = ""
            for (var i = 0; i < 8; i++) { var c = get("cmd." + i); if (c.length) cmd = c }
            return cmd
        }
        function waitCmd(want) {
            for (var i = 0; i < 40 && lastCmd() !== want; i++) wait(25)
            compare(lastCmd(), want)
        }

        function test_1_off() {
            load_state('{"nfc":"off","cards":[]}', 0)
            compare(state().phase, "off")
            verify(title().indexOf("Card emulator") >= 0)
            verify(statusText().indexOf("NFC is off") >= 0)
            verify(find(loader.item, "patchmanNfcHint").text.indexOf("Turn on NFC in Settings") >= 0)
            compare(findAll(loader.item, "patchmanNfcRow").length, 0)     // no rows while off
            // r43 (owner's request): the page covered, as the network pages without Wi-Fi; opened from
            // Settings, its button turns NFC on as Sony's checkbox does (nfcOnOffToggled, once)
            var off = find(loader.item, "patchmanNfcOff")
            verify(off.visible)
            compare(find(off, "patchmanNfcOffIcon").status, Image.Ready)
            verify(off.settings === settingsScreen)
            var button = find(off, "patchmanNfcOffButton")
            verify(button.visible)
            settingsScreen.toggles = 0
            button.clicked()
            button.clicked()                               // (a second tap while it comes on: nothing)
            compare(settingsScreen.toggles, 1)
            verify(find(off, "patchmanNfcOffState").text.indexOf("NFC") >= 0)
            // opened from Home (no Settings screen above it): no button, where the switch is instead
            off.settings = null
            verify(!button.visible)
            off.asked = false
            verify(find(off, "patchmanNfcOffState").text.indexOf("Bluetooth") >= 0)
            off.findSettings()
            // NFC on: the panel goes
            put("state.json", '{"nfc":"idle","cards":[]}')
            tryCompare(off, "visible", false, 3000)
        }

        function test_2_cards_listed() {
            load_state('{"nfc":"idle","cards":[' +
                       '{"name":"My card","type":"felica","id":"0101020304050607"},' +
                       '{"name":"Plain","type":"felica","id":"0102030405060708"},' +
                       '{"name":"Bad","type":"invalid","id":""}]}', 3)
            var rows = findAll(loader.item, "patchmanNfcRow")
            compare(rows.length, 3)
            compare(find(rows[0], "patchmanNfcRowName").text, "My card")
            compare(find(rows[1], "patchmanNfcRowName").text, "Plain")
            verify(find(rows[0], "patchmanNfcRowType").text.indexOf("FeliCa card") >= 0)
            verify(find(rows[2], "patchmanNfcRowType").text.indexOf("Not a valid card file") >= 0)
            // r43 (owner's request): a FeliCa card's line mark (NfcTypes.js); none for a broken file
            verify(find(rows[0], "patchmanNfcRowLogo").visible)
            verify(String(find(rows[0], "patchmanNfcRowLogo").source).indexOf("images/type_felica.png") >= 0)
            compare(find(rows[0], "patchmanNfcRowLogo").status, Image.Ready)
            verify(!find(rows[2], "patchmanNfcRowLogo").visible)
            var i
            verify(find(loader.item, "patchmanNfcCategory").text.indexOf("Cards") >= 0)
            // nothing marked active when idle
            for (i = 0; i < 3; i++)
                verify(!find(rows[i], "patchmanNfcRowMark").visible)
        }

        function test_3_tap_emulates() {
            load_state('{"nfc":"idle","cards":[{"name":"My card","type":"felica","id":"0101020304050607"}]}', 1)
            mouseClick(findAll(loader.item, "patchmanNfcRow")[0], 100, 44)
            waitCmd("emulate My card")
        }

        function test_4_emulating_shows_prompt_and_stop() {
            load_state('{"nfc":"emulating","active":"My card","cards":[{"name":"My card","type":"felica","id":"0101020304050607"}]}', 1)
            verify(statusText().indexOf("Emulating My card") >= 0)
            verify(find(loader.item, "patchmanNfcHint").text.indexOf("Hold the reader to the N mark") >= 0)
            var row = findAll(loader.item, "patchmanNfcRow")[0]
            verify(find(row, "patchmanNfcRowType").text.indexOf("Emulating") >= 0)
            verify(find(row, "patchmanNfcRowMark").visible)
            mouseClick(row, 100, 44)
            waitCmd("stop")
        }

        // r43 (owner's request): the card stays emulated after the page closes (background)
        function test_4b_leaving_keeps_emulation() {
            load_state('{"nfc":"emulating","active":"My card","cards":[{"name":"My card","type":"felica","id":"0101020304050607"}]}', 1)
            for (var i = 0; i < 8; i++) put("cmd." + i, "")
            verify(loader.item.close(), "Back (not adding): the page may close")
            wait(150)
            compare(lastCmd(), "", "nothing sent on close: the card stays emulated")
            load_state('{"nfc":"idle","cards":[]}', 0)    // a clean state for the next test
        }

        // r43 (owner's request): Add a card stays under the title; press and hold a card: Edit, Remove
        function test_4c_card_menu() {
            var st = '{"nfc":"idle","add":"","addSeq":0,"cards":[{"name":"My card","type":"felica","id":"0101020304050607"},' +
                     '{"name":"Two","type":"felica","id":"0101020304050608"}]'
            load_state(st + '}', 2)
            wait(200)                                   // (the earlier tests' rows gone)
            var page = loader.item
            var addRow = find(page, "patchmanNfcAddRow")
            verify(addRow.visible && addRow.parent === page, "Add a card is the page's own row, not in the list")
            compare(find(addRow, "patchmanNfcAddMark").status, Image.Ready)
            var rows = findAll(page, "patchmanNfcRow"), row = null
            for (var r = 0; r < rows.length; r++)
                if (rows[r].visible && find(rows[r], "patchmanNfcRowName").text === "My card") row = rows[r]   // (the newest)
            verify(row !== null)
            var options = find(page, "patchmanNfcOptions")
            verify(!options.open)
            mousePress(row, 100, 40)
            wait(900)                                   // (Qt's press-and-hold: 800 ms)
            mouseRelease(row, 100, 40)
            verify(options.open, "press and hold: the card's menu")
            compare(options.title, "My card")
            for (var c = 0; c < 8; c++) put("cmd." + c, "")
            options.chosen("remove:My card"); options.close()
            var confirm = find(page, "patchmanNfcConfirm")
            verify(confirm.open && confirm.title.indexOf("My card") >= 0, "Remove is asked first")
            verify(!page.close(), "Back closes the question first")
            verify(!confirm.open)
            compare(lastCmd(), "", "nothing removed without the answer")
            options.chosen("remove:My card"); options.close()
            confirm.chosen("remove:My card"); confirm.close()
            waitCmd("remove My card")
            // Edit: the same form, filled from the card's file
            for (c = 0; c < 8; c++) put("cmd." + c, "")
            options.chosen("edit:Two"); options.close()
            var form = find(page, "patchmanNfcAdd")
            verify(page.adding && form.visible)
            compare(form.editName, "Two")
            verify(title().indexOf("Edit card") >= 0)
            waitCmd("open Two")
            put("state.json", st + ',"open":{"seq":1,"name":"Two","text":"type=felica\\nidm=0101020304050608\\nsystem=0003\\nck=00112233445566778899AABBCCDDEEFF\\n"}}')
            tryCompare(form, "idm", "0101020304050608", 2000)
            compare(form.system, "0003")
            compare(form.ck, "00112233445566778899AABBCCDDEEFF")
            compare(form.name, "Two")
            form.set("name", "Two renamed")
            for (c = 0; c < 8; c++) put("cmd." + c, "")
            find(form, "patchmanNfcAddSave").tapped()
            waitCmd("edit Two\nTwo renamed\ntype=felica\nidm=0101020304050608\nsystem=0003\nck=00112233445566778899AABBCCDDEEFF\n")
            put("state.json", st.replace('"add":"","addSeq":0', '"add":"Card saved","addSeq":1') + ',"open":{"seq":1,"name":"Two","text":""}}')
            tryCompare(page, "adding", false, 2000)
            compare(form.editName, "")
            load_state('{"nfc":"idle","cards":[]}', 0)
        }

        function test_5_empty() {
            load_state('{"nfc":"idle","cards":[]}', 0)
            verify(find(loader.item, "patchmanNfcEmpty").text.indexOf("No cards") >= 0)
        }

        function relang(code, marker) {
            Tr.force(code)
            root.viewstyle.empty_string = marker
            wait(40)
        }

        function test_5b_helper_message_translated() {
            load_state('{"nfc":"error","message":"Card emulator unavailable","cards":[]}', 0)
            verify(statusText().indexOf("Card emulator unavailable") >= 0)
            relang("ja", "m")
            verify(statusText().indexOf("カードエミュレーターを使用できません") >= 0)
            relang("", "")
        }

        // r43: Settings > Card emulator (NfcRow.qml), under Sony's NFC checkbox: says what is emulated, that
        // NFC is off, or that the helper is not running (and is then disabled); a tap opens the page
        function test_7_settings_row() {
            var page = Qt.createQmlObject('import QtQuick 2.3; QtObject { property int opened: 0; function openNfcPanel() { opened++ } '
                                          + 'function onReleased() {} function pressedYPosition(y) {} function movingYPosition(y) {} }', root)
            var row = Qt.createComponent("nfc/NfcRow.qml").createObject(root, {})
            verify(row !== null)
            row.attach(page)
            var s = find(row, "patchmanNfcState")
            verify(s !== null)
            s.stateUrl = root.dir + "row-state.json"
            s.commandUrl = root.dir + "row-cmd"
            s.interval = 50
            compare(row.description, "Card emulator unavailable")   // no helper yet
            verify(!row.enable)
            put("row-state.json", '{"nfc":"off","cards":[]}')
            tryCompare(row, "description", "NFC is off", 2000)
            verify(row.enable)
            put("row-state.json", '{"nfc":"idle","cards":[{"name":"Lite","type":"felica","id":"0101"}]}')
            tryCompare(row, "description", "Off", 2000)
            put("row-state.json", '{"nfc":"emulating","active":"Lite","cards":[{"name":"Lite","type":"felica","id":"0101"}]}')
            tryCompare(row, "description", "Emulating Lite", 2000)
            row.clicked()
            compare(page.opened, 1, "a tap opens the card emulator page")
            row.visible = false
            verify(!s.active, "read only while Settings shows the row")
            row.destroy()
            page.destroy()
        }

        // r43 (owner's request): Add a card makes a card on the Walkman: its ID, its card key (optional)
        // and a name (typed with Sony's keyboard; set() is what its OK does), Save sends pmnfc `add`;
        // pmnfc's answer closes the form or says why it refused
        function test_8_add_card() {
            var st = '{"nfc":"idle","cards":[{"name":"Lite","type":"felica","id":"0101112233445566"}],"add":"","addSeq":0'
            load_state(st + '}', 1)
            var page = loader.item
            var addRow = find(page, "patchmanNfcAddRow")
            verify(addRow.visible)
            var form = find(page, "patchmanNfcAdd")
            verify(!form.visible)
            mouseClick(addRow)
            verify(page.adding && form.visible)
            verify(title().indexOf("Add a card") >= 0)
            // r43 (owner's request): Read from a card fills in the card ID from the card held to the N mark
            var readRow = find(form, "patchmanNfcAddRead")
            verify(readRow.visible && !readRow.dim)
            for (var c = 0; c < 8; c++) put("cmd." + c, "")
            readRow.tapped()
            verify(form.reading)
            waitCmd("read")
            put("state.json", st + ',"read":{"seq":1,"state":"waiting","idm":"","type":""}}')
            tryCompare(state(), "readState", "waiting", 2000)
            verify(form.reading, "still waiting for the card")
            put("state.json", st + ',"read":{"seq":1,"state":"done","idm":"01015566778899AA","type":"felica","system":"0003"}}')
            tryCompare(form, "reading", false, 2000)
            compare(form.idm, "01015566778899AA")
            compare(form.system, "0003", "a scanned card's own system code is kept")
            verify(readRow.value.indexOf("Card read") >= 0, readRow.value)
            // no card held: said so
            for (c = 0; c < 8; c++) put("cmd." + c, "")
            readRow.tapped()
            waitCmd("read")
            put("state.json", st + ',"read":{"seq":2,"state":"timeout","idm":"","type":""}}')
            tryCompare(form, "reading", false, 2000)
            verify(readRow.value.indexOf("No card was held") >= 0, readRow.value)
            compare(String(readRow.valueColor), "#ff5a5a", "what went wrong is in red")
            // tapped again while waiting: stopped
            for (c = 0; c < 8; c++) put("cmd." + c, "")
            readRow.tapped()
            verify(form.reading)
            waitCmd("read")
            readRow.tapped()
            verify(!form.reading)
            waitCmd("read-stop")
            form.reset()
            compare(form.idm, "")
            compare(form.system, "")
            // r43 (owner's request): a generated card ID (0101 and 6 random bytes), another on a tap
            find(form, "patchmanNfcAddIdSource_generate").tapped()
            compare(form.idSource, "generate")
            verify(/^0101[0-9A-F]{12}$/.test(form.idm), form.idm)
            var first = form.idm, again = false
            for (var g = 0; g < 5 && !again; g++) { find(form, "patchmanNfcAddIdm").tapped(); again = form.idm !== first }
            verify(again && /^0101[0-9A-F]{12}$/.test(form.idm), "a tap on the ID makes another")
            verify(find(form, "patchmanNfcAddIdm").value.indexOf(form.idm) === 0)
            find(form, "patchmanNfcAddIdSource_enter").tapped()
            compare(form.idSource, "enter")
            compare(form.idm, "", "back to typing: the generated ID goes")
            // the card's rows: its ID, its key (optional), the name; no type to choose
            verify(find(form, "patchmanNfcAddIdm").visible && find(form, "patchmanNfcAddCk").visible)
            compare(find(form, "patchmanNfcAddType_felica"), null)
            var ckv = find(form, "patchmanNfcAddCk").value   // (in the language test_6 left)
            verify(ckv.indexOf("Optional") >= 0 || ckv.indexOf("選填") >= 0 || ckv.indexOf("任意") >= 0, ckv)
            form.set("idm", " 0101aabbccddeeff ")
            compare(form.idm, "0101AABBCCDDEEFF")
            verify(find(form, "patchmanNfcAddSave").dim, "no name: Save waits")
            form.set("name", "My card")
            verify(!find(form, "patchmanNfcAddSave").dim)
            for (var i = 0; i < 8; i++) put("cmd." + i, "")
            find(form, "patchmanNfcAddSave").tapped()
            verify(form.saving)
            waitCmd("add My card\ntype=felica\nidm=0101AABBCCDDEEFF\n")
            // pmnfc refuses: the reason, the form stays
            put("state.json", st.replace('"add":"","addSeq":0', '"add":"A card ID is 16 hex digits","addSeq":1') + '}')
            tryCompare(form, "saving", false, 2000)
            verify(find(form, "patchmanNfcAddError").text.indexOf("16") >= 0)
            verify(page.adding)
            // the card key: kept short on its row, in the card's lines
            form.set("ck", "00112233 44556677 8899aabb ccddeeff")
            compare(form.ck, "00112233445566778899AABBCCDDEEFF")
            verify(find(form, "patchmanNfcAddCk").value.indexOf("0011…EEFF") >= 0)
            for (i = 0; i < 8; i++) put("cmd." + i, "")
            find(form, "patchmanNfcAddSave").tapped()
            waitCmd("add My card\ntype=felica\nidm=0101AABBCCDDEEFF\nck=00112233445566778899AABBCCDDEEFF\n")
            // pmnfc adds it: the form closes and is empty again, the card is listed
            put("state.json", '{"nfc":"idle","cards":[{"name":"Lite","type":"felica","id":"0101112233445566"},{"name":"My card","type":"felica","id":"0101AABBCCDDEEFF"}],"add":"Card added","addSeq":2}')
            tryCompare(page, "adding", false, 2000)
            compare(form.name, "")
            compare(form.ck, "")
            compare(findAll(page, "patchmanNfcRow").length, 2)
            // Back closes the form first, then the page
            mouseClick(addRow)
            verify(page.adding)
            verify(!page.close(), "Back while adding: the form closes, the page stays")
            verify(!page.adding)
            verify(page.close(), "Back again: the page closes")
        }

        function test_6_language() {
            load_state('{"nfc":"off","cards":[]}', 0)
            relang("ja", "a")
            verify(title().indexOf("カードエミュレーター") >= 0)
            relang("zh_TW", "b")
            verify(title().indexOf("卡片模擬器") >= 0)
            root.viewstyle.empty_string = ""
        }
    }
}
