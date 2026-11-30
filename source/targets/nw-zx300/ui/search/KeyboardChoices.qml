import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "Keyboards.js" as Kb

// Settings > Device Settings > Text Input as checkboxes
Column {
    id: choices
    objectName: "patchmanKeyboardChoices"
    property Item screen: null
    property Item list: null
    property var sonyModel: screen ? screen.keyboardListModel : null
    property string url: Kb.LIST_URL
    property var fileIds: []                 // keyboards.txt as read or written
    property var itemIds: ({})               // keyboard -> Sony's item_id (Sony's model)
    property string sonyCurrent: ""          // Sony's choice (its model's isChecked)
    readonly property var order: Kb.LIST
    // Checked keyboards: keyboards.txt's listed here, otherwise Sony's choice
    readonly property var checkedIds: {
        var out = []
        for (var i = 0; i < order.length; i++)
            if (fileIds.indexOf(order[i]) >= 0) out.push(order[i])
        return out.length ? out : [sonyCurrent.length ? sonyCurrent : Kb.SONY_DEFAULT]
    }

    x: list ? list.x : 0
    y: list ? list.y : 0
    width: 480

    function attach(screenItem, listView) {
        screen = screenItem
        list = listView
        if (list) list.visible = false
        read()
    }

    // row of Sony's model as Sony's delegate sees it
    function note(id, itemId, isSonyChoice) {
        var m = {}
        for (var k in itemIds) m[k] = itemIds[k]
        m[id] = itemId
        itemIds = m
        if (isSonyChoice) sonyCurrent = id
        else if (sonyCurrent === id) sonyCurrent = ""
    }

    function toggle(id) {
        var c = checkedIds.slice()
        var at = c.indexOf(id)
        if (at >= 0) {
            if (c.length === 1) return               // last keyboard stays
            c.splice(at, 1)
        } else {
            c.push(id)
        }
        var o = order
        c.sort(function (a, b) { return o.indexOf(a) - o.indexOf(b) })
        fileIds = c
        write(c)
        if (screen && sonyCurrent.length && c.indexOf(sonyCurrent) < 0) {
            for (var i = 0; i < c.length; i++) {
                if (Kb.isSony(c[i]) && itemIds[c[i]] !== undefined) {
                    screen.keyboardChanged(itemIds[c[i]])
                    break
                }
            }
        }
    }

    property var reader: null
    property var writer: null
    function read() {
        if (writer && writer.readyState !== XMLHttpRequest.DONE) return
        var xhr = new XMLHttpRequest()
        reader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || choices.reader !== xhr) return
            choices.fileIds = Kb.parse(xhr.responseText)
        }
        xhr.open("GET", url + "?r=" + Date.now())
        xhr.send()
    }
    function write(ids) {
        reader = null
        var xhr = new XMLHttpRequest()
        writer = xhr
        xhr.open("PUT", url)
        xhr.send(Kb.serialize(ids))
    }
    onVisibleChanged: if (visible) read()
    Component.onCompleted: if (!list) read()

    // Sony's model, if any: Sony's choice and the item_ids
    Repeater {
        model: choices.sonyModel
        Item {
            readonly property string kbId: Kb.idForLabel(label, item_id)
            readonly property bool sonyChoice: isChecked
            onSonyChoiceChanged: choices.note(kbId, item_id, sonyChoice)
            Component.onCompleted: choices.note(kbId, item_id, sonyChoice)
        }
    }
    Repeater {
        model: Kb.LIST
        SettingItemCheckbox {
            objectName: "patchmanKeyboard_" + modelData
            title: Kb.name(modelData) + viewstyle.empty_string
            checked: choices.checkedIds.indexOf(modelData) >= 0
            onClicked: choices.toggle(modelData)
        }
    }
}
