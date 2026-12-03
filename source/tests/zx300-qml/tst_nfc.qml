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
            // r45 (owner's request): the status stays under Add a card while the list scrolls, as it does
            var statusArea = find(loader.item, "patchmanNfcStatusArea"), addRow = find(loader.item, "patchmanNfcAddRow")
            verify(statusArea.parent === loader.item, "the status is the page's own, not in the list")
            compare(statusArea.y, addRow.y + addRow.height)
            verify(statusArea.height > 0)
            // with Sony's row separator at its bottom, as under Add a card
            var line = find(statusArea, "patchmanNfcStatusLine")
            verify(/sep(arator)?_sub2\.png$/.test(String(line.source)), String(line.source))
            compare(line.y + line.height, statusArea.height)
            verify(findAll(loader.item, "patchmanNfcRow")[0].mapToItem(loader.item, 0, 0).y >= statusArea.y + statusArea.height,
                   "the list starts under it")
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

        // r45 (owner's request): the page's Options (Sony's Options button, NetHome): "Emulate with screen
        // off" in Sony's option menu (kMid9211), a radio mark on while it is set; chosen, it toggles
        // (pmnfc's screen-off on|off); without Sony's dialog manager, Patchman's own menu
        function test_4d_options_screen_off() {
            var page = loader.item
            var card = '"cards":[{"name":"My card","type":"felica","id":"0101020304050607"}]'
            load_state('{"nfc":"emulating","active":"My card","screenOff":false,' + card + '}', 1)
            verify(!state().screenOff)
            var sony = Qt.createQmlObject('import QtQuick 2.3; QtObject { signal selected(var item_id); signal closed(); signal accepted(); signal rejected(); '
                                          + 'property string lastName: ""; property var lastModel: null; '
                                          + 'function open(name, top, bottom, model) { lastName = name; lastModel = model; return "OptionMenu" } }', root)
            page.dialogs = sony
            page.showOptions()
            compare(sony.lastName, "kMid9211")
            var m = sony.lastModel
            compare(m.count(), 1)
            compare(m.listData(0), "Emulate with screen off")
            compare(m.listIndex(0), 100)
            compare(m.level(0), 1)
            compare(m.parentIndex(0), -1)
            compare(m.type(0), 0)
            var off = m.coverIcon(0)
            verify(off.indexOf("data:image/png;base64,") === 0)
            verify(page.sonyMenuOpen)
            verify(!find(page, "patchmanNfcOptions").open, "Sony's menu, not Patchman's")
            for (var c = 0; c < 8; c++) put("cmd." + c, "")
            sony.selected(100)
            sony.accepted()
            verify(!page.sonyMenuOpen)
            waitCmd("screen-off on")
            verify(state().screenOff, "shown at once")
            state().poll()
            wait(150)
            verify(state().screenOff, "a state read before the helper took it does not undo it")
            load_state('{"nfc":"emulating","active":"My card","screenOff":true,' + card + '}', 1)
            verify(state().screenOff)
            page.showOptions()
            verify(sony.lastModel.coverIcon(0) !== off && sony.lastModel.coverIcon(0).indexOf("data:image/png;base64,") === 0,
                   "the mark on while it is set")
            sony.closed()                               // closed without a choice: nothing sent
            verify(!page.sonyMenuOpen)
            for (c = 0; c < 8; c++) put("cmd." + c, "")
            sony.selected(100)
            wait(200)
            compare(lastCmd(), "")
            Tr.force("ja")
            page.showOptions()
            compare(sony.lastModel.listData(0), "画面オフ中もエミュレート")
            sony.closed()
            Tr.force("zh_TW")
            page.showOptions()
            compare(sony.lastModel.listData(0), "螢幕關閉時繼續模擬")
            sony.closed()
            Tr.force("")
            // without Sony's dialog manager: Patchman's own menu, the same row
            page.dialogs = null
            page.showOptions()
            var options = find(page, "patchmanNfcOptions")
            verify(options.open)
            compare(options.title, "Options")
            options.chosen("screen-off:"); options.close()
            waitCmd("screen-off off")
            verify(!state().screenOff)
            sony.destroy()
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


        // r45 (owner: "Add a full splash screen for 3 seconds (preserving navbar and status bar) when
        // NFC is scanned by other readers, and can be dismissed with back button"): the splash for a
        // new read (state.json "reads"), between Sony's status bar and navigation bar, with the card;
        // Back (the navigation bar's first slot) closes it; it goes by itself after its time; a count
        // from before it first read the state is not shown, nor one that went back
        function test_9_splash_on_a_read() {
            var c = Qt.createComponent("nfc/NfcSplash.qml")
            verify(c.status === Component.Ready, c.errorString())
            put("brightness", "120\n")
            var sp = c.createObject(root, { showMs: 1500 })
            var s = sp.nfcState
            s.stateUrl = root.dir + "splash-state.json"
            s.commandUrl = root.dir + "splash-cmd"
            s.interval = 50
            var st = function (reads) {
                return '{"nfc":"emulating","active":"My card","message":"","cards":[{"name":"My card","type":"felica","id":"0101112233445566"}],"reads":' + reads + '}'
            }
            put("splash-state.json", st(4))
            tryCompare(sp, "seen", 4, 2000)
            wait(200)
            verify(!sp.shown, "a count from before the splash read the state")
            var panel = find(sp, "patchmanNfcSplashPanel"), back = find(sp, "patchmanNfcSplashBack")
            verify(!panel.visible && !back.visible)
            put("splash-state.json", st(5))
            tryCompare(sp, "shown", true, 2000)
            compare(panel.y, 54, "under Sony's status bar")
            compare(panel.height, 800 - 54 - 72, "above Sony's navigation bar")
            tryCompare(panel, "opacity", 1, 1000)
            compare(find(sp, "patchmanNfcSplashTitle").text, "Card read")
            compare(find(sp, "patchmanNfcSplashCard").text, "My card")
            verify(find(sp, "patchmanNfcSplashType").visible, "the card's type")
            // r45: the check badge on the NFC mark's lower right pops in and draws its check
            var badge = find(sp, "patchmanNfcSplashBadge"), check = find(sp, "patchmanNfcSplashCheck")
            verify(badge.visible)
            tryCompare(badge, "scale", 1, 1500)
            tryCompare(check, "progress", 1, 1500)
            verify(badge.x > 112 / 2 && badge.y > 92 / 2, "on the mark's lower right")
            verify(back.visible)
            compare(back.y, 800 - 72)
            mouseClick(back)
            verify(!sp.shown, "Back closes it")
            compare(sp.dismissals, 1)
            tryCompare(panel, "visible", false, 1000)
            put("splash-state.json", st(6))
            tryCompare(sp, "shown", true, 2000)
            compare(find(sp, "patchmanNfcSplashCheck").progress < 1 || find(sp, "patchmanNfcSplashBadge").scale < 1, true,
                    "each splash plays the badge again")
            tryCompare(sp, "shown", false, 4000)            // by itself after showMs
            compare(sp.dismissals, 1)
            put("splash-state.json", st(0))                  // NfcService started again
            tryCompare(sp, "seen", 0, 2000)
            verify(!sp.shown)
            put("splash-state.json", st(1))
            tryCompare(sp, "shown", true, 2000)
            sp.dismiss()
            // a read with the screen off (pmnfc wakes it): the splash waits for the backlight, then
            // shows for its whole time; a screen that stays off drops it
            put("brightness", "0\n")
            put("splash-state.json", st(2))
            tryCompare(sp, "waitingForScreen", true, 2000)
            wait(400)
            verify(!sp.shown, "not while the screen is off")
            put("brightness", "120\n")
            tryCompare(sp, "shown", true, 2000)
            verify(!sp.waitingForScreen)
            sp.dismiss()
            sp.screenWaitMs = 500
            put("brightness", "0\n")
            put("splash-state.json", st(3))
            tryCompare(sp, "waitingForScreen", true, 2000)
            tryCompare(sp, "waitingForScreen", false, 3000)
            verify(!sp.shown, "the screen stayed off: no splash")
            put("brightness", "120\n")
            wait(400)
            verify(!sp.shown)
            // r45 (owner: "Don't show splash over USB-connected page"): a transparent layer above the
            // splash (one holding Sony's bars) is looked through; a screen of Sony's drawn above it
            // (its USB-connected page) takes the read: no splash, then or after the page closes
            var glass = Qt.createQmlObject('import QtQuick 2.3; Item { anchors.fill: parent; Item { anchors.fill: parent; '
                + 'Rectangle { width: parent.width; height: 54; color: "#202020" } } '
                + 'Item { anchors.fill: parent; Repeater { model: 5000; Rectangle { x: index % 480; y: 760; width: 1; height: 1; color: "#303030" } } } }', root)
            put("splash-state.json", st(4))
            tryCompare(sp, "shown", true, 2000)
            compare(sp.covered, 0)
            sp.dismiss()
            // (Sony's: in a Loader of no size above the crowd of items elsewhere on the screen)
            var page = Qt.createQmlObject('import QtQuick 2.3; Item { anchors.fill: parent; z: 1; Item { '
                + 'Rectangle { objectName: "usbPage"; width: 480; height: 800; color: "#000000" } } }', root)
            put("splash-state.json", st(5))
            tryCompare(sp, "covered", 1, 2000)
            verify(!sp.shown, "not under Sony's page")
            compare(sp.coveredBy().objectName, "usbPage")
            page.visible = false                             // Back leaves Sony's page
            wait(300)
            verify(!sp.shown, "the read under the page is not shown after it")
            put("splash-state.json", st(6))
            tryCompare(sp, "shown", true, 2000)
            sp.dismiss()
            page.destroy(); glass.destroy()
            // Sony's USB-connected page (its MSC page) shown under the splash: no splash; the page
            // gone or hidden (Back, or another page opened over it): shown
            put("MSC.qml", 'import QtQuick 2.3\nRectangle { width: 480; height: 800; color: "#000000"\n'
                + '    Rectangle { x: 125; y: 190; width: 230; height: 95; color: "#ffffff" } }\n')
            tryVerify(function () { return get("MSC.qml").indexOf("Rectangle") >= 0 }, 2000)
            var mc = Qt.createComponent(root.dir + "MSC.qml")
            verify(mc.status === Component.Ready, mc.errorString())
            sp.z = 2
            var msc = mc.createObject(root, { z: 1 })
            verify(String(msc).indexOf("MSC") === 0, String(msc))
            put("splash-state.json", st(7))
            tryCompare(sp, "covered", 2, 2000)
            wait(200)
            verify(!sp.shown, "not over Sony's USB-connected page")
            verify(sp.onUsbPage())
            msc.visible = false                              // Back leaves it
            verify(!sp.onUsbPage())
            put("splash-state.json", st(8))
            tryCompare(sp, "shown", true, 2000)
            compare(sp.covered, 2)
            sp.dismiss()
            msc.destroy()
            sp.destroy()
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
