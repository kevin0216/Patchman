import QtQuick 2.3
// Stand-in for Sony's InputContextProxyHelper (records calls)
QtObject {
    id: helper
    property var calls: []
    property string opened: ""
    property var inputPanel: null
    // Focus record at each close, and overlapping plugin loads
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
