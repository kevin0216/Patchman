import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NfcText.js" as Tn
import "NfcTypes.js" as Ty
import "../common"
import "../common/ListEdges.js" as Edges
import "../common/OptionMarks.js" as Marks
import "../net" as Net

// Settings > Card emulator page (also opened from Home)
Rectangle {
    id: page
    objectName: "patchmanNfcPanel"
    color: viewstyle.bgcolor.D1
    signal closed()
    readonly property int leftMargin: 20
    property bool adding: false
    signal titleTapped()
    // false if Back closed something over the list, true when it may close
    function close() {
        if (options.open || confirm.open) { options.close(); confirm.close(); return false }
        if (extras.item && extras.item.open) { extras.item.close(); return false }
        if (adding) {
            addForm.closeKeyboard()
            addForm.reset()
            adding = false
            return false
        }
        return true
    }
    function editCard(name) { addForm.startEdit(name); adding = true }

    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    NfcState { id: nfc; active: page.visible && page.screenLit }   // the closed page stays until another opens

    // Page options: Sony's option menu, otherwise our own
    property var dialogs: null
    property bool sonyMenuOpen: false
    QtObject {
        id: sonyMenu
        property var rows: []
        function count() { return rows.length }
        function level(i) { return 1 }
        function listData(i) { return rows[i] ? rows[i].label : "" }
        function listIndex(i) { return 100 + i }
        function parentIndex(i) { return -1 }
        function type(i) { return 0 }
        function coverIcon(i) { return rows[i] ? rows[i].icon : "" }
    }
    function optionRows() {
        return [{ label: Tn.t("Emulate with screen off"), action: "screen-off:",
                  icon: nfc.screenOff ? Marks.radioOn : Marks.radioOff }]
    }
    function showOptions() {
        if (sonyMenuOpen || options.open || confirm.open) return
        var rows = optionRows()
        if (dialogs && typeof dialogs.open === "function") {
            sonyMenu.rows = rows
            var shown = dialogs.open("kMid9211", "", "", sonyMenu)
            if (shown && shown !== "NoneDialog") {
                sonyMenuOpen = true
                dialogs.selected.connect(sonySelected)
                dialogs.closed.connect(sonyClosed)
                dialogs.accepted.connect(sonyClosed)
                dialogs.rejected.connect(sonyClosed)
                return
            }
        }
        options.show(Tn.t("Options"), rows)
    }
    function sonySelected(id) {
        var row = sonyMenu.rows[parseInt(id) - 100]
        sonyClosed()
        if (row) option(row.action)
    }
    function sonyClosed() {
        if (!sonyMenuOpen) return
        sonyMenuOpen = false
        dialogs.selected.disconnect(sonySelected)
        dialogs.closed.disconnect(sonyClosed)
        dialogs.accepted.disconnect(sonyClosed)
        dialogs.rejected.disconnect(sonyClosed)
    }
    function option(action) {
        if (action === "screen-off:") nfc.setScreenOff(!nfc.screenOff)
    }

    MouseArea { anchors.fill: parent }   // block taps to Settings underneath

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanNfcTitle"
        z: 11
        titleText: (page.adding ? (addForm.editName.length ? Tn.t("Edit card") : Tn.t("Add a card"))
                    : Tn.t("Card emulator")) + viewstyle.empty_string
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
        MouseArea { anchors.fill: parent; onClicked: page.titleTapped() }
    }

    // Add a card, fixed under the title (whenever the helper runs)
    Item {
        id: addRow
        objectName: "patchmanNfcAddRow"
        anchors.top: titleArea.bottom
        width: 480
        height: visible ? 84 : 0
        visible: nfc.installed
        z: 4
        Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
        Image {
            anchors.fill: parent
            visible: addArea.pressed
            source: "qrc:/list_full_pressed.png"
        }
        Image {
            id: addMark
            objectName: "patchmanNfcAddMark"
            x: page.leftMargin
            anchors.verticalCenter: parent.verticalCenter
            source: "images/add_card.png"
        }
        SCmnLabel {
            x: addMark.x + 40 + 16
            width: 480 - x - page.leftMargin
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: Tn.t("Add a card") + viewstyle.empty_string
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.L
            font.weight: Font.Light
        }
        Image {
            anchors.bottom: parent.bottom
            source: "qrc:/assets/images/separator_sub2.png"
        }
        MouseArea {
            id: addArea
            anchors.fill: parent
            onClicked: { addForm.reset(); page.adding = true }
        }
    }

    // Status line under Add a card, like Sony's connection state
    Item {
        id: statusArea
        objectName: "patchmanNfcStatusArea"
        anchors.top: addRow.bottom
        width: 480
        height: status.text.length ? statusCol.height + 24 : 0
        clip: true
        z: 4
        Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
        Column {
            id: statusCol
            x: page.leftMargin
            y: 12
            SCmnLabel {
                id: status
                objectName: "patchmanNfcStatus"
                width: 440
                wrapMode: Text.WordWrap
                text: (nfc.radioOff ? Tn.t("NFC is off")
                       : nfc.emulating ? Tn.t("Emulating %1", nfc.activeCard)
                       : nfc.message.length ? Tn.t(nfc.message) : "") + viewstyle.empty_string
                color: nfc.phase === "error" ? Tn.errorColor : viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNfcHint"
                width: 440
                visible: text.length > 0
                wrapMode: Text.WordWrap
                text: (nfc.radioOff ? Tn.t("Turn on NFC in Settings")
                       : nfc.emulating ? Tn.t("Hold the reader to the N mark") : "") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
        // Sony's row separator under it
        Image {
            objectName: "patchmanNfcStatusLine"
            anchors.bottom: parent.bottom
            source: "qrc:/assets/images/separator_sub2.png"
        }
    }

    Flickable {
        id: flick
        anchors.top: statusArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        clip: true

        Column {
            id: column
            width: 480

            // Card list, under Sony's category label and sub separator
            Item {
                width: 480
                visible: !nfc.radioOff && nfc.cards.length > 0
                height: visible ? 30 + listTitle.height + separator.height : 0
                SCmnLabel {
                    id: listTitle
                    objectName: "patchmanNfcCategory"
                    x: page.leftMargin
                    y: 30
                    width: 440
                    text: Tn.t("Cards") + viewstyle.empty_string
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Normal
                }
                Image {
                    id: separator
                    anchors.top: listTitle.bottom
                    source: "qrc:/assets/images/separator_sub.png"
                }
            }

            Repeater {
                model: nfc.radioOff ? [] : nfc.cards
                delegate: Item {
                    objectName: "patchmanNfcRow"
                    width: 480
                    height: 84
                    readonly property bool isActive: nfc.emulating && nfc.activeCard === modelData.name
                    Image {
                        anchors.fill: parent
                        visible: rowArea.pressed
                        source: "qrc:/list_full_pressed.png"
                    }
                    SCmnLabel {
                        id: cardName
                        objectName: "patchmanNfcRowName"
                        anchors.left: parent.left
                        anchors.leftMargin: page.leftMargin
                        width: rowLogo.visible ? 340 : 360
                        height: parent.height / 2
                        text: modelData.name
                        elide: Text.ElideRight
                        color: viewstyle.textcolor.L1
                        verticalAlignment: Text.AlignBottom
                        font.pixelSize: viewstyle.textsize.L
                        font.weight: Font.Light
                    }
                    SCmnLabel {
                        objectName: "patchmanNfcRowType"
                        anchors.left: parent.left
                        anchors.leftMargin: page.leftMargin
                        anchors.top: cardName.bottom
                        width: rowLogo.visible ? 340 : 360
                        height: parent.height / 2
                        text: ((modelData.type === "invalid" ? Tn.t("Not a valid card file")
                                : Tn.t(Ty.label(modelData.type) || "FeliCa card"))
                               + (parent.isActive ? "  ·  " + Tn.t("Emulating") : "")) + viewstyle.empty_string
                        color: parent.isActive ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L2
                        verticalAlignment: Text.AlignTop
                        font.pixelSize: viewstyle.textsize.S
                        font.weight: Font.Light
                    }
                    // If a card type has its own mark, then show it (NfcTypes.js)
                    Image {
                        id: rowLogo
                        objectName: "patchmanNfcRowLogo"
                        visible: Ty.logo(modelData.type).length > 0
                        anchors.right: parent.right
                        anchors.rightMargin: 24
                        anchors.verticalCenter: parent.verticalCenter
                        source: visible ? Ty.logo(modelData.type) : ""
                    }
                    // small N glyph while emulating (where Sony marks the active item)
                    Text {
                        objectName: "patchmanNfcRowMark"
                        visible: parent.isActive
                        anchors.right: rowLogo.visible ? rowLogo.left : parent.right
                        anchors.rightMargin: rowLogo.visible ? 16 : 24
                        anchors.verticalCenter: parent.verticalCenter
                        text: "N"
                        color: viewstyle.textcolor.Y1
                        font.family: viewstyle.font_family
                        font.pixelSize: viewstyle.textsize.L
                        font.weight: Font.DemiBold
                    }
                    Image {
                        anchors.bottom: parent.bottom
                        source: "qrc:/assets/images/separator_sub2.png"
                    }
                    MouseArea {
                        id: rowArea
                        // finger position for the edge glow (ui/common)
                        onPressed: Edges.press(rowArea, mouse.y)
                        onPositionChanged: Edges.move(rowArea, mouse.y)
                        onReleased: Edges.release(rowArea)
                        onCanceled: Edges.release(rowArea)
                        anchors.fill: parent
                        onClicked: parent.isActive ? nfc.stop() : nfc.emulate(modelData.name)
                        // card menu
                        onPressAndHold: options.show(modelData.name, [{ label: Tn.t("Edit"), action: "edit:" + modelData.name },
                                                                      { label: Tn.t("Remove"), action: "remove:" + modelData.name }])
                    }
                }
            }

            // no cards, or NFC off: Sony's quiet note line
            SCmnLabel {
                objectName: "patchmanNfcEmpty"
                x: page.leftMargin
                width: 440
                height: text.length ? implicitHeight + 40 : 0
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (nfc.radioOff ? ""
                       : !nfc.installed ? ""
                       : nfc.cards.length === 0 ? Tn.t("No cards") : "") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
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

    // NFC off: page covered, like the network pages without Wi-Fi
    NfcOffNotice {
        id: offNotice
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        z: 6
        visible: nfc.radioOff && !page.adding
    }
    // Card menu (press and hold), Remove asks first
    Net.RowOptions {
        id: options
        objectName: "patchmanNfcOptions"
        anchors.fill: parent
        z: 30
        onChosen: {
            var i = action.indexOf(":"), what = action.substr(0, i), name = action.substr(i + 1)
            if (what === "edit") page.editCard(name)
            else if (what === "screen-off") page.option(action)     // page options
            else if (what === "remove")
                confirm.show(Tn.t("Remove %1?", name), [{ label: Tn.t("Remove"), action: "remove:" + name },
                                                        { label: Tn.t("Cancel"), action: "cancel:" }])
        }
    }
    Net.RowOptions {
        id: confirm
        objectName: "patchmanNfcConfirm"
        anchors.fill: parent
        z: 31
        onChosen: if (action.indexOf("remove:") === 0) nfc.remove(action.substr(7))
    }
    // Local build's own page (NfcTypes.js extraPage), on top
    Loader {
        id: extras
        anchors.fill: parent
        z: 40
        source: Ty.extraPage
        onLoaded: { item.page = page; item.nfc = nfc }
    }

    NfcAddCard {
        id: addForm
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        z: 5
        visible: page.adding
        nfc: nfc
        onDone: page.adding = false
    }
}
