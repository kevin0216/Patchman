import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NfcText.js" as Tn
import "../common"

// Card emulator > Add a card form
Rectangle {
    id: form
    objectName: "patchmanNfcAdd"
    color: viewstyle.bgcolor.D1
    property var nfc: null
    signal done()
    readonly property int leftMargin: 20

    property string idm: ""           // 16 hex digits
    property string system: ""        // system code, when a read card had other than 88B4
    property string idSource: "enter" // "enter" (typed or read) or "generate"
    function newGenIdm() {             // FeliCa maker code 01 01, then 6 random bytes
        var s = "0101"
        for (var i = 0; i < 6; i++) { var b = Math.floor(Math.random() * 256); s += (b < 16 ? "0" : "") + b.toString(16).toUpperCase() }
        idm = s
    }
    function chooseIdSource(key) {
        if (saving || key === idSource) return
        idSource = key
        error = ""
        if (key === "generate") newGenIdm()
        else idm = ""
    }
    property string editName: ""      // card being edited ("" = new card)
    property int openFrom: -1         // nfc.openSeq before its open, -1 = nothing asked
    property string name: ""
    property string ck: ""            // card key (CK) of a Lite-S card, optional (MAC_A)
    property int waitSeq: -1          // nfc.addSeq when Save was tapped, -1 = nothing waiting
    property string error: ""
    readonly property bool ready: name.length > 0 && idm.length > 0
    readonly property bool saving: waitSeq >= 0

    ////////////////////
    // Card read on N //
    ////////////////////
    property int readFrom: -1           // nfc.readSeq before the request, -1 = not reading
    readonly property bool reading: readFrom >= 0
    property string readNote: ""        // last read note (NfcText.js key)
    readonly property bool readFailed: readNote.length > 0 && readNote !== "Card read"
    function startRead() {
        if (!nfc || saving) return
        if (reading) { stopRead(); return }
        readNote = ""
        error = ""
        readFrom = nfc.readSeq
        nfc.read()
    }
    function stopRead() {
        if (!reading) return
        readFrom = -1
        if (nfc) nfc.readStop()
    }
    function readAnswered() {
        if (!reading || !nfc || nfc.readSeq <= readFrom || nfc.readState === "waiting") return
        readFrom = -1
        var st = nfc.readState
        if (st === "done") { idSource = "enter"; idm = nfc.readIdm; system = nfc.readSystem === "88B4" ? "" : nfc.readSystem; readNote = "Card read" }
        else if (st === "nfc-off") readNote = "Turn on NFC to read a card"
        else if (st === "timeout") readNote = "No card was held to the N mark"
        else if (st !== "cancelled") readNote = "Could not read the card"
    }
    Connections { target: form.nfc; onReadSeqChanged: form.readAnswered(); onReadStateChanged: form.readAnswered() }
    onVisibleChanged: if (!visible) stopRead()

    function reset() {
        stopRead(); readNote = ""
        idm = ""; system = ""; name = ""; ck = ""; error = ""; waitSeq = -1; idSource = "enter"
        editName = ""; openFrom = -1
        flick.contentY = 0
    }
    // Edit a card: its file lines from pmnfc (openAnswered fills the form)
    function startEdit(cardName) {
        reset()
        if (!nfc) return
        editName = cardName
        name = cardName
        openFrom = nfc.openSeq
        nfc.open(cardName)
    }
    // card file value for key (last line), "" without one
    function fileValue(text, key) {
        var v = ""
        var lines = String(text).split("\n")
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i].replace(/^\s+|\s+$/g, "")
            var eq = l.indexOf("=")
            if (l.charAt(0) === "#" || eq < 0) continue
            if (l.substr(0, eq).replace(/\s+$/, "") === key) v = l.substr(eq + 1).replace(/^\s+/, "")
        }
        return v
    }
    function openAnswered() {
        if (openFrom < 0 || !nfc || nfc.openSeq <= openFrom || nfc.openName !== editName) return
        openFrom = -1
        var text = nfc.openText
        if (!text.length) { error = "Card not found"; return }
        idm = fileValue(text, "idm").toUpperCase()
        ck = fileValue(text, "ck").toUpperCase()
        system = fileValue(text, "system").toUpperCase()
    }
    Connections { target: form.nfc; onOpenSeqChanged: form.openAnswered() }
    // card file lines (same format as one written on a computer)
    function cardLines() {
        return "type=felica\nidm=" + idm + "\n" + (system.length ? "system=" + system + "\n" : "")
               + (ck.length ? "ck=" + ck + "\n" : "")
    }
    function save() {
        if (!ready || saving || !nfc || openFrom >= 0) return
        error = ""
        waitSeq = nfc.addSeq
        if (editName.length) nfc.edit(editName, name, cardLines())
        else nfc.add(name, cardLines())
        noAnswer.restart()
    }
    function answered() {
        if (!saving || nfc.addSeq <= waitSeq) return
        waitSeq = -1
        noAnswer.stop()
        if (nfc.addResult === "Card added" || nfc.addResult === "Card saved") { reset(); done() }
        else error = nfc.addResult.length ? nfc.addResult : "Could not save the card"
    }
    Connections { target: form.nfc; onAddSeqChanged: form.answered() }
    // If pmnfc isn't answering, then say so instead of waiting forever
    Timer { id: noAnswer; interval: 6000; onTriggered: if (form.saving) { form.waitSeq = -1; form.error = "Could not save the card" } }

    /////////////////////
    // Sony's keyboard //
    /////////////////////
    property var imeComponent: null
    property var ime: null
    property string editing: ""
    function windowRoot() {
        var root = form
        while (root.parent) root = root.parent
        return root
    }
    function edit(field) {
        if (ime || saving) return
        if (!imeComponent) {
            var c = Qt.createComponent("qrc:/components/ImePanelPopup.qml")
            if (c.status !== Component.Ready) { console.log("[PatchmanNfc] keyboard unavailable: " + c.errorString()); return }
            imeComponent = c
        }
        // ID and key Latin only, the name takes the last keyboard used
        var latin = Qt.ImhLatinOnly | Qt.ImhNoPredictiveText
        var props = field === "idm" ? {imeType: "English", inputPanelImh: latin | Qt.ImhPreferUppercase, initInputContent: idm, inputMaxLength: 16}
                  : field === "ck" ? {imeType: "English", inputPanelImh: latin | Qt.ImhPreferUppercase, initInputContent: ck, inputMaxLength: 32}
                  : {imeType: "", inputPanelImh: Qt.ImhNone, initInputContent: name, inputMaxLength: 40}
        props.hasVolumeBar = true
        var popup = imeComponent.createObject(windowRoot(), props)
        if (!popup) return
        ime = popup
        editing = field
        popup.z = 1000
        // Use the popup's own Cancel and OK (nav bar needs Sony's C++)
        for (var i = 0; i < popup.children.length; i++)
            if ("properties" in popup.children[i]) popup.children[i].visible = false
        popup.inputTitle = labelFor(field)
        popup.okButtonClicked.connect(function (value) {
            var f = form.editing
            form.closeKeyboard()
            form.set(f, value)
        })
        popup.cancelButtonClicked.connect(function () { form.closeKeyboard() })
    }
    function set(field, value) {
        var v = String(value).replace(/^\s+|\s+$/g, "")
        error = ""
        if (field === "idm") idm = v.toUpperCase()
        else if (field === "ck") ck = v.replace(/\s/g, "").toUpperCase()
        else if (field === "name") name = v
    }
    function closeKeyboard() {
        var popup = ime
        ime = null
        editing = ""
        if (popup) popup.destroy()
    }
    Component.onDestruction: { closeKeyboard(); stopRead() }
    function labelFor(field) {
        return field === "idm" ? Tn.t("Card ID") : field === "ck" ? Tn.t("Card key") : Tn.t("Name")
    }

    MouseArea { anchors.fill: parent }   // block taps to the list underneath

    Flickable {
        id: flick
        anchors.fill: parent
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        clip: true

        Column {
            id: column
            width: 480

            // Read from a card
            NfcListRow {
                objectName: "patchmanNfcAddRead"
                title: (form.reading ? Tn.t("Reading a card…") : Tn.t("Read from a card")) + viewstyle.empty_string
                value: (form.reading ? Tn.t("Hold the card to the N mark")
                        : form.nfc && form.nfc.radioOff ? Tn.t("Turn on NFC to read a card")
                        : form.readNote.length ? Tn.t(form.readNote)
                        : Tn.t("Hold a card to the N mark to fill this in")) + viewstyle.empty_string
                dim: !!form.nfc && form.nfc.radioOff && !form.reading
                valueColor: !form.reading && form.readFailed ? Tn.errorColor : viewstyle.textcolor.L2
                onTapped: form.startRead()
            }

            // Card
            Item {
                width: 480
                height: 30 + catCard.height + catCardSep.height
                SCmnLabel {
                    id: catCard
                    x: form.leftMargin
                    y: 30
                    width: 440
                    text: Tn.t("Card") + viewstyle.empty_string
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Normal
                }
                Image { id: catCardSep; anchors.top: catCard.bottom; source: "qrc:/assets/images/separator_sub.png" }
            }
            // card ID typed (or read), or generated
            Repeater {
                model: [ { key: "enter", label: "Type or read an ID" }, { key: "generate", label: "Generate an ID" } ]
                delegate: NfcListRow {
                    objectName: "patchmanNfcAddIdSource_" + modelData.key
                    readonly property bool chosen: form.idSource === modelData.key
                    title: Tn.t(modelData.label) + viewstyle.empty_string
                    leftInset: 88
                    Image {
                        width: 88; height: 88
                        anchors.verticalCenter: parent.verticalCenter
                        source: "qrc:/btn_radio_" + (parent.chosen ? "on" : "off") + "_" + (parent.down ? "pressed" : "normal") + "_88.png"
                    }
                    onTapped: form.chooseIdSource(modelData.key)
                }
            }
            NfcListRow {
                objectName: "patchmanNfcAddIdm"
                title: Tn.t("Card ID") + viewstyle.empty_string
                value: (form.idSource === "generate" ? form.idm + "  ·  " + Tn.t("Generated · tap to change")
                        : form.idm.length ? form.idm : Tn.t("16 hex digits")) + viewstyle.empty_string
                onTapped: form.idSource === "generate" ? form.newGenIdm() : form.edit("idm")
            }
            // card key, for a reader's MAC_A check (the card never gives it out)
            NfcListRow {
                objectName: "patchmanNfcAddCk"
                title: Tn.t("Card key") + viewstyle.empty_string
                value: (form.ck.length ? form.ck.substr(0, 4) + "…" + form.ck.substr(form.ck.length - 4)
                        : Tn.t("32 hex digits") + " · " + Tn.t("Optional")) + viewstyle.empty_string
                onTapped: form.edit("ck")
            }
            NfcListRow {
                objectName: "patchmanNfcAddName"
                title: Tn.t("Name") + viewstyle.empty_string
                value: (form.name.length ? form.name : Tn.t("Not set")) + viewstyle.empty_string
                onTapped: form.edit("name")
            }

            // why the card was refused (pmnfc's answer), as the page's status line
            SCmnLabel {
                objectName: "patchmanNfcAddError"
                x: form.leftMargin
                width: 440
                height: text.length ? implicitHeight + 24 : 0
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (form.error.length ? Tn.t(form.error) : "") + viewstyle.empty_string
                color: Tn.errorColor
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            NfcListRow {
                objectName: "patchmanNfcAddSave"
                title: (form.saving ? Tn.t("Saving…") : Tn.t("Save")) + viewstyle.empty_string
                dim: !form.ready || form.saving
                onTapped: form.save()
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: flick }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.height < flick.contentHeight
    }
}
