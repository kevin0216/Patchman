import QtQuick 2.3

// Sony's list edge glow for our lists
Item {
    id: edges
    objectName: "patchmanListEdges"
    property Item list: null
    x: list ? list.x : 0
    y: list ? list.y : 0
    width: list ? list.width : 0
    height: list ? list.height : 0
    z: list ? list.z + 1 : 1
    visible: !!list && list.visible
    enabled: false
    property string topMask: "qrc:/ic_list_full_end_mask_upper.png"
    property string bottomMask: "qrc:/ic_list_full_end_mask_lower.png"

    // finger in this item's coords ("up" = finger moving down)
    property real firstY: -1
    property bool pullingTop: false
    property bool pullingBottom: false
    readonly property bool small: !list || list.height >= list.contentHeight
    readonly property bool atTop: !!list && list.atYBeginning
    readonly property bool atBottom: !!list && list.atYEnd
    readonly property bool moving: !!list && list.movingVertically

    // MouseArea behind the rows (and the room below a short list)
    Component {
        id: behindRows
        MouseArea {
            objectName: "patchmanListEdgesBehind"
            z: -1
            x: 0
            y: edges.list ? edges.list.originY : 0
            width: edges.list ? edges.list.width : 0
            height: edges.list ? Math.max(edges.list.contentHeight, edges.list.height) : 0
            onPressed: edges.press(mapToItem(edges, 0, mouse.y).y)
            onPositionChanged: edges.move(mapToItem(edges, 0, mouse.y).y)
            onReleased: edges.release()
            onCanceled: edges.release()
        }
    }
    property Item behind: null
    function attach() {
        if (behind) { behind.destroy(); behind = null }
        if (list && list.contentItem) behind = behindRows.createObject(list.contentItem)
    }
    onListChanged: attach()
    Component.onCompleted: attach()

    function press(y) { firstY = y }
    function move(y) {
        if (firstY < 0) { pullingTop = false; pullingBottom = false; return }
        pullingTop = y > firstY
        pullingBottom = y < firstY
        update()
    }
    function release() {
        pullingTop = false
        pullingBottom = false
        firstY = -1
        update()
    }
    function update() {
        if (small) state = pullingTop ? "TopEdgeOn" : pullingBottom ? "BottomEdgeOn" : "EdgeOff"
        else if (atTop && (pullingTop || moving)) state = "TopEdgeOn"
        else if (atTop) state = "EdgeOff"
        else if (atBottom && (pullingBottom || moving)) state = "BottomEdgeOn"
        else if (atBottom) state = "EdgeOff"
        else if (state !== "") state = "None"
    }
    onAtTopChanged: update()
    onAtBottomChanged: update()
    onMovingChanged: update()
    onSmallChanged: update()

    states: [
        State { name: "TopEdgeOn"; PropertyChanges { target: topImage; opacity: 1 } PropertyChanges { target: bottomImage; opacity: 0 } },
        State { name: "BottomEdgeOn"; PropertyChanges { target: topImage; opacity: 0 } PropertyChanges { target: bottomImage; opacity: 1 } },
        State { name: "EdgeOff"; PropertyChanges { target: topImage; opacity: 0 } PropertyChanges { target: bottomImage; opacity: 0 } },
        State { name: "None"; PropertyChanges { target: topImage; opacity: 0 } PropertyChanges { target: bottomImage; opacity: 0 } }
    ]
    transitions: [
        Transition {
            to: "TopEdgeOn"
            NumberAnimation { target: topImage; property: "opacity"; duration: 100 }
            NumberAnimation { target: bottomImage; property: "opacity"; duration: 0 }
        },
        Transition {
            to: "BottomEdgeOn"
            NumberAnimation { target: topImage; property: "opacity"; duration: 0 }
            NumberAnimation { target: bottomImage; property: "opacity"; duration: 100 }
        },
        Transition {
            to: "EdgeOff"
            NumberAnimation { target: topImage; property: "opacity"; duration: 100 }
            NumberAnimation { target: bottomImage; property: "opacity"; duration: 100 }
        },
        Transition {
            to: "None"
            NumberAnimation { target: topImage; property: "opacity"; duration: 0 }
            NumberAnimation { target: bottomImage; property: "opacity"; duration: 0 }
        }
    ]

    Image {
        id: topImage
        objectName: "patchmanListEdgeTop"
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: sourceSize.height
        source: edges.topMask
        opacity: 0
        visible: opacity > 0
    }
    Image {
        id: bottomImage
        objectName: "patchmanListEdgeBottom"
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right }
        height: sourceSize.height
        source: edges.bottomMask
        opacity: 0
        visible: opacity > 0
    }
}
