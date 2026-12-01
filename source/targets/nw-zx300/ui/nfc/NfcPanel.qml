import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "NfcText.js" as Tn
import "NfcTypes.js" as Ty
import "../net" as Net

// NW-ZX300 port r43: Settings ▸ Card emulator, laid out as Sony's own list screens (the Bluetooth /
// Wi-Fi screens) and built from the same parts: ScreenTitleArea, SCmnLabel, the category label with
// Sony's sub separator, and 84 px list rows with Sony's pressed background and separator. The
// Walkman presents the chosen card as a FeliCa card to a reader; tapping a row starts or stops it, as
// tapping a Wi-Fi network connects it. The cards are the pmnfc helper's card files, from a computer
// or made here (Add a card).
//
// Back: Sony's back key reaches Settings' closePeqPanel(), which calls close() here first.
// r43 (owner's request): Add a card makes a card on the Walkman itself (NfcAddCard.qml, over the
// list); Back closes that form first. The page is also opened from Home (ui/net/NfcHomePage.qml).
// r43 (owner's request): Add a card is a row of its own under the title, which stays while the list
// scrolls; pressing and holding a card offers Edit (the same form) and Remove (asked first). A card
// stays emulated after the page closes (the status bar shows the card emulator's mark), with the
// Walkman's own NFC reader off meanwhile; tap the card again to stop it. A local build may add a page
// of its own (NfcTypes.js extraPage), told when the title is tapped.
Rectangle {
    id: page
    objectName: "patchmanNfcPanel"
    color: viewstyle.bgcolor.D1
    signal closed()
    readonly property int leftMargin: 20
    property bool adding: false
    signal titleTapped()
    // false while something over the list was open (Back closed it), true when the page may close.
    // The emulated card stays (owner's request): it is stopped only by tapping it.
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

    NfcState { id: nfc }

    MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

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

    // r43: Add a card, under the title, staying while the list scrolls (whenever the helper runs)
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

    Flickable {
        id: flick
        anchors.top: addRow.bottom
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

            // The status, as Sony shows a connection state: the card being emulated and the prompt to
            // hold the reader to the N mark, or that NFC is off.
            Item {
                width: 480
                height: status.text.length ? statusCol.height + 24 : 0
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
            }

            // The card list, under Sony's category label and sub separator.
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
                    // r43 (owner's request): a card type with a mark of its own shows it (NfcTypes.js)
                    Image {
                        id: rowLogo
                        objectName: "patchmanNfcRowLogo"
                        visible: Ty.logo(modelData.type).length > 0
                        anchors.right: parent.right
                        anchors.rightMargin: 24
                        anchors.verticalCenter: parent.verticalCenter
                        source: visible ? Ty.logo(modelData.type) : ""
                    }
                    // Sony marks the active item on the right; here a small N glyph while emulating.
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
                        anchors.fill: parent
                        onClicked: parent.isActive ? nfc.stop() : nfc.emulate(modelData.name)
                        // r43 (owner's request): the card's menu
                        onPressAndHold: options.show(modelData.name, [{ label: Tn.t("Edit"), action: "edit:" + modelData.name },
                                                                      { label: Tn.t("Remove"), action: "remove:" + modelData.name }])
                    }
                }
            }

            // No cards, or NFC off: Sony's quiet explanatory line.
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
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.height < flick.contentHeight
    }

    // r43 (owner's request): NFC off: the page covered, as the network pages without Wi-Fi
    NfcOffNotice {
        id: offNotice
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        z: 6
        visible: nfc.radioOff && !page.adding
    }
    // r43 (owner's request): a card's menu (press and hold), and Remove asked first
    Net.RowOptions {
        id: options
        objectName: "patchmanNfcOptions"
        anchors.fill: parent
        z: 30
        onChosen: {
            var i = action.indexOf(":"), what = action.substr(0, i), name = action.substr(i + 1)
            if (what === "edit") page.editCard(name)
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
    // a local build's own page (NfcTypes.js extraPage), over everything; it decides when it shows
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
