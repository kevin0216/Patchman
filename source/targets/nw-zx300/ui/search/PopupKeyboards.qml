import QtQuick 2.3
import "Keyboards.js" as Kb

// Keyboards for Sony's text popup, for every field that opens it
Item {
    id: pk
    objectName: "patchmanKeyboards"
    width: popup ? popup.width : 0
    height: popup ? popup.height : 0

    property Item popup: parent ? parent.parent : null
    property Item edit: null
    property var proxy: null
    property int callerImh: 0
    property string callerType: ""
    property var cycle: []                   // keyboards the globe goes through
    property string current: ""              // keyboard shown ("" = Sony's, chosen by Sony)
    property bool hooked: false              // in Sony's popup
    property bool started: false
    property bool decided: false
    property bool adopting: false
    property var zhuyin: null
    property string listUrl: Kb.LIST_URL
    property string lastUrl: Kb.LAST_URL
    property string zhuyinUrl: Qt.resolvedUrl("ZhuyinKeyboard.qml")
    property string sonyImages: "qrc:/"
    readonly property bool globeShown: decided && cycle.length > 1
    // Sony's nav bar in this popup and its 4th button (option menu), if any
    property Item navigationBar: null
    property Item optionButton: null
    property string imageDir: Qt.resolvedUrl("images/")

    function prop(name, fallback) {
        return popup && typeof popup[name] === "number" ? popup[name] : fallback
    }
    readonly property int titleTop: popup && popup.hasVolumeBar === false ? prop("popupTopMargin", 28) : prop("popupVolumeTopMargin", 82)
    readonly property int titleHeight: prop("imePopupTitleHeight", 88)
    readonly property int keyboardTop: titleTop + titleHeight + prop("inputFieldHeight", 105) + prop("buttonHeight", 60)
    readonly property int keyboardBottom: height - prop("imePanelBottomMargin", 72)

    //////////////////
    // Sony's popup //
    //////////////////

    Component.onCompleted: {
        if (!popup || typeof popup.onImeTypeChanged !== "function") return
        hooked = true
        if (parent) parent.z = 2                      // over Sony's keyboard panel, made later
        if (popup.hasLoaded === true) {
            // Sony made its keyboard before this file loaded (title set at once)
            adopting = true
            start()
        } else {
            popup.hasLoaded = true                    // Sony's title waits for start()
        }
    }
    Connections {
        target: pk.hooked ? pk.popup : null
        ignoreUnknownSignals: true
        onInputTitleChanged: if (!pk.started && pk.popup.inputTitle !== "") pk.start()
    }
    function start() {
        started = true
        try {
            begin()
        } catch (e) {
            // If anything goes wrong here, then the field gets Sony's own keyboard
            console.log("[PatchmanKeyboards] " + e)
            decided = true
            if (!adopting) popup.onImeTypeChanged()
        }
    }
    function begin() {
        edit = findEdit(popup, 0)
        proxy = findProxy()
        for (var n = 0; n < popup.children.length; n++) {
            var c = popup.children[n]
            if (c !== pk.parent && c.optionMenuOpened !== undefined) navigationBar = c
        }
        if (navigationBar)
            for (n = 0; n < navigationBar.children.length; n++)
                if (navigationBar.children[n].objectName === "OptionButton") optionButton = navigationBar.children[n]
        callerImh = prop("inputPanelImh", 0)
        callerType = popup.imeType ? String(popup.imeType) : ""
        if (adopting) current = callerType
        // Cancel and OK first commit the syllable being typed
        for (var i = 0; i < popup.children.length; i++) {
            var b = popup.children[i]
            if (b !== pk.parent && b.pressedComponent !== undefined && b.pressed !== undefined) b.pressed.connect(pk.commit)
        }
        readSettings()
    }
    function commit() {
        if (zhuyin && zhuyin.visible) zhuyin.commit()
    }
    function findEdit(item, depth) {
        if (!item || depth > 4) return null
        for (var i = 0; i < item.children.length; i++) {
            var c = item.children[i]
            if (c === pk || c === pk.parent) continue
            if (c.cursorPosition !== undefined && c.maximumLength !== undefined) return c
            var found = findEdit(c, depth + 1)
            if (found) return found
        }
        return null
    }
    function findProxy() {
        var list = popup && popup.resources ? popup.resources : []
        for (var i = 0; i < list.length; i++)
            if (list[i] && typeof list[i].createInputPanel === "function") return list[i]
        return null
    }

    //////////////
    // Settings //
    //////////////

    property var reader: null
    function readSettings() {
        var xhr = new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || pk.reader !== xhr) return
            var list = Kb.parse(xhr.responseText)
            if (!list.length) { pk.settle(list, []); return }
            var last = new XMLHttpRequest()
            pk.reader = last
            last.onreadystatechange = function () {
                if (last.readyState !== XMLHttpRequest.DONE || pk.reader !== last) return
                pk.settle(list, Kb.parse(last.responseText))
            }
            last.open("GET", pk.lastUrl + "?r=" + Date.now())
            last.send()
        }
        xhr.open("GET", listUrl + "?r=" + Date.now())
        xhr.send()
        fallback.restart()
    }
    // files didn't answer: Sony's own keyboard
    Timer { id: fallback; interval: 600; onTriggered: if (!pk.decided) { pk.reader = null; pk.settle([], []) } }

    function settle(list, last) {
        if (decided) return
        fallback.stop()
        decided = true
        try {
            choose(list, last)
        } catch (e) {
            console.log("[PatchmanKeyboards] " + e)
            cycle = []
            if (!adopting) sony(callerType)
        }
    }
    function choose(list, last) {
        if (!list.length) { cycle = []; if (!adopting) sony(callerType); return }
        if (Kb.latinField(callerImh)) {
            // Passwords, numbers, addresses: English or number layout, no globe
            cycle = []
            if (list.indexOf(Kb.ZHUYIN) >= 0) show(Kb.ZHUYIN)
            else if (!adopting) sony(callerType)
            return
        }
        cycle = list
        // globe takes the place of Sony's option button
        if (cycle.length > 1 && optionButton && optionButton.visible) optionButton.visible = false
        show(list.indexOf(last[0]) >= 0 ? last[0] : list[0])
    }

    ///////////////
    // Switching //
    ///////////////

    function show(id) {
        if (id === Kb.ZHUYIN && !showZhuyin()) id = ""
        else if (id !== Kb.ZHUYIN) sony(id.indexOf("item:") === 0 ? callerType : id)
        current = id
    }
    function next() { pick(Kb.next(cycle, current)) }
    // Switch to a checked keyboard (globe tap or the held list)
    function pick(id) {
        picking = false
        if (!id || !id.length || id === current || cycle.indexOf(id) < 0) return
        if (zhuyin && zhuyin.visible) zhuyin.commit()
        show(id)
        var xhr = new XMLHttpRequest()
        saver = xhr                                   // kept until done
        xhr.open("PUT", lastUrl)
        xhr.send(Kb.serialize([id]))
    }
    property var saver: null
    // Close Sony's plugin first, or switching back can crash (SIGSEGV)
    function leavePlugin() {
        if (!proxy || typeof proxy.closeInputContextPlugin !== "function") return
        var root = pk
        while (root.parent) root = root.parent
        var park = null
        for (var i = 0; i < root.children.length; i++)
            if (root.children[i].objectName === "patchmanFocusPark") park = root.children[i]
        if (!park && root !== pk)
            park = Qt.createQmlObject('import QtQuick 2.3; Item { objectName: "patchmanFocusPark"; width: 0; height: 0 }', root)
        var field = edit
        if (field) field.enabled = false
        try {
            if (park) park.forceActiveFocus()
            proxy.closeInputContextPlugin()
        } finally {
            if (field) field.enabled = true
        }
    }
    // Sony's keyboard for imeType type, via Sony's own path
    function sony(type) {
        if (zhuyin) zhuyin.visible = false
        if (adopting && type === current) return
        if (!popup || typeof popup.onImeTypeChanged !== "function") return
        popup.imeType = type
        if (typeof popup.inputPanelImh === "number") popup.inputPanelImh = callerImh
        leavePlugin()                                 // Sony's createImePanel refocuses the field
        popup.onImeTypeChanged()
    }
    function showZhuyin() {
        if (!zhuyin) {
            var c = Qt.createComponent(zhuyinUrl)
            if (c.status !== Component.Ready) {
                console.log("[PatchmanKeyboards] Zhuyin keyboard unavailable: " + c.errorString())
                cycle = []
                sony(callerType)
                return false
            }
            zhuyin = c.createObject(pk, {target: edit, sonyImages: sonyImages})
            zhuyin.globe.connect(pk.next)
        }
        // Close Sony's plugin so Zhuyin types into the field alone
        leavePlugin()                                 // field gets focus again below
        zhuyin.allowZhuyin = !Kb.latinField(callerImh)
        zhuyin.allowLetters = !Kb.numbersOnly(callerImh)
        zhuyin.setLayout(Kb.layoutFor(callerImh))
        zhuyin.globeVisible = false                   // globe is ours, one place for all keyboards
        zhuyin.x = 0
        zhuyin.y = Qt.binding(function () { return pk.keyboardTop })
        zhuyin.width = Qt.binding(function () { return pk.width })
        zhuyin.height = Qt.binding(function () { return pk.keyboardBottom - pk.keyboardTop })
        zhuyin.visible = true
        if (edit) {
            edit.focus = false
            edit.forceActiveFocus()
        }
        return true
    }

    // Globe: nav bar's 4th slot (120 x 72), drawn like Sony's nav icons
    Item {
        id: globe
        objectName: "patchmanGlobe"
        z: 1                                          // over the Zhuyin keyboard
        visible: pk.globeShown
        x: pk.width - width
        y: pk.keyboardBottom
        width: 120
        height: pk.height - pk.keyboardBottom
        Image {
            objectName: "patchmanGlobeNormal"
            anchors.centerIn: parent
            visible: !globeArea.pressed
            source: pk.imageDir + "globe_normal.png"
        }
        Image {
            objectName: "patchmanGlobePressed"
            anchors.centerIn: parent
            visible: globeArea.pressed
            source: pk.imageDir + "globe_pressed.png"
        }
        // Tap: next keyboard, hold 0.5 s: the list
        MouseArea {
            id: globeArea
            anchors.fill: parent
            property bool held: false
            onPressed: {
                held = false
                if (!pk.picking) holdTimer.restart()
            }
            onPositionChanged: if (held) pk.pickIndex = picker.rowAt(globeArea, mouse.x, mouse.y)
            onReleased: {
                holdTimer.stop()
                var i = pk.pickIndex
                pk.pickIndex = -1
                if (held && i >= 0) pk.pick(pk.cycle[i])
            }
            onCanceled: {
                holdTimer.stop()
                held = false
                pk.pickIndex = -1
            }
            onClicked: {
                if (held) return
                if (pk.picking) pk.picking = false
                else pk.next()
            }
            Timer {
                id: holdTimer
                interval: 500
                onTriggered: {
                    globeArea.held = true
                    pk.picking = true
                }
            }
        }
    }

    // Held list, drawn like Sony's option menu
    property bool picking: false
    property int pickIndex: -1                        // row under the finger while the globe is held
    onGlobeShownChanged: if (!globeShown) picking = false
    MouseArea {
        objectName: "patchmanKeyboardPickerOutside"
        anchors.fill: parent
        z: 0.5                                        // over the keyboards, under the globe
        visible: picker.visible
        onClicked: pk.picking = false
    }
    Item {
        id: picker
        objectName: "patchmanKeyboardPicker"
        z: 2
        visible: pk.picking && pk.globeShown
        readonly property int cell: 88
        width: 349
        height: pk.cycle.length * (cell + 1) - 1 + 10
        x: pk.width - 24 - width
        y: pk.height - 90 - height
        function rowAt(from, x, y) {
            var p = from.mapToItem(rows, x, y)
            if (p.x < 0 || p.x >= rows.width || p.y < 0 || p.y >= rows.height) return -1
            var i = Math.floor(p.y / (cell + 1))
            return i < pk.cycle.length ? i : -1
        }
        MouseArea { anchors.fill: parent }            // keyboard under it takes nothing
        BorderImage {
            anchors.fill: parent
            source: picker.visible ? "qrc:/popup_option.png" : ""
            border { left: 5; top: 5; right: 5; bottom: 5 }
            horizontalTileMode: BorderImage.Stretch
            verticalTileMode: BorderImage.Stretch
        }
        Column {
            id: rows
            y: 5
            width: parent.width
            Repeater {
                model: picker.visible ? pk.cycle : []
                Item {
                    id: row
                    objectName: "patchmanKeyboardPick_" + modelData
                    width: rows.width
                    height: index === pk.cycle.length - 1 ? picker.cell : picker.cell + 1
                    readonly property bool down: rowArea.pressed || pk.pickIndex === index
                    readonly property bool chosen: modelData === pk.current
                    BorderImage {
                        width: parent.width
                        height: picker.cell
                        source: row.down ? "qrc:/list_option_4s_no_separator_pressed.png" : "qrc:/list_option_4s_no_separator_normal.png"
                        border { left: 5; right: 5 }
                        horizontalTileMode: BorderImage.Stretch
                        verticalTileMode: BorderImage.Stretch
                        smooth: false
                    }
                    Image {
                        objectName: "patchmanKeyboardPickDot"
                        width: picker.cell
                        height: picker.cell
                        source: "qrc:/btn_radio_" + (row.chosen ? "on" : "off") + "_" + (row.down ? "pressed" : "normal") + "_88.png"
                    }
                    Text {
                        objectName: "patchmanKeyboardPickName"
                        x: picker.cell
                        width: parent.width - picker.cell - 20
                        height: picker.cell
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        font { pixelSize: viewstyle.textsize.L; weight: Font.Light }
                        color: viewstyle.textcolor.L1
                        text: Kb.name(modelData) || modelData
                    }
                    BorderImage {
                        y: picker.cell
                        width: parent.width
                        height: 1
                        visible: index < pk.cycle.length - 1
                        source: "qrc:/separator_option.png"
                        border { left: 5; right: 5 }
                        horizontalTileMode: BorderImage.Stretch
                        smooth: false
                    }
                    MouseArea {
                        id: rowArea
                        anchors.fill: parent
                        onClicked: pk.pick(modelData)
                    }
                }
            }
        }
    }
}
