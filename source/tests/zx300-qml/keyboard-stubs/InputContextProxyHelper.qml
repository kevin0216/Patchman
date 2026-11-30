import QtQuick 2.3
// Stand-in for Sony's InputContextProxyHelper (ext.lib.inputcontextproxy, in Sony's proxy plugin):
// the same functions, recorded in `calls`; its keyboard panel is an empty Item named after the plugin.
QtObject {
    id: helper
    property var calls: []
    property string opened: ""
    property var inputPanel: null
    // (r42: Sony's plugins keep the focused object and must never be left holding the popup's field:
    // whether `watched`, the field, had the focus each time a plugin was left (close), and how often a
    // plugin was loaded while another still was, which leaves that one inside Sony's open)
    property Item watched: null
    property var focusAtSwitch: []
    property int openedOverOpen: 0
    function noteFocus() { var f = focusAtSwitch.slice(); f.push(!!watched && watched.activeFocus); focusAtSwitch = f }
    function log(s) { var c = calls.slice(); c.push(s); calls = c }
    function openInputContextPlugin(pluginFileName, resourceUri, force) {
        if (opened !== "") openedOverOpen++
        log("open " + pluginFileName)
        opened = pluginFileName
        return true
    }
    function closeInputContextPlugin() {
        noteFocus()
        destroyInputPanel()
        log("close")
        opened = ""
        return true
    }
    function createInputPanel(parent) {
        destroyInputPanel()
        inputPanel = panel.createObject(parent, {lib: opened})
        log("panel " + opened)
        return inputPanel
    }
    function destroyInputPanel() {
        if (inputPanel) {
            inputPanel.destroy()
            inputPanel = null
        }
    }
    function showInputPanel() { log("show") }
    function hideInputPanel() {}
    property Component panel: Component {
        Item {
            objectName: "stubSonyPanel"
            property string lib
            width: parent ? parent.width : 0
            height: parent ? parent.height : 0
        }
    }
}
