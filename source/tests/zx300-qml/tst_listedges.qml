import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/common"
import "../../targets/nw-zx300/ui/common/ListEdges.js" as Edges

// Host test for targets/nw-zx300/ui/common/ListEdges.qml (r45, owner's request): Sony's list edge
// glow on the port's own lists. Sony's logic (Settings' setState): at an edge, a finger pulling
// further or the list still moving shows that edge's mask (fading in); the finger lifted or the list
// stopped there fades it out; leaving the edge hides it at once. A short list shows the edge the
// finger pulls toward. Sony's mask images are the player's (qrc:), not here: the states and the
// masks' opacity are what is checked.
Item {
    id: root
    width: 480
    height: 800

    Flickable {
        id: flick
        y: 100
        width: 480
        height: 400
        contentHeight: column.height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        Column {
            id: column
            width: 480
            Repeater {
                model: 12
                delegate: Item {
                    objectName: "row" + index
                    width: 480
                    height: 84
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        onPressed: Edges.press(area, mouse.y)
                        onPositionChanged: Edges.move(area, mouse.y)
                        onReleased: Edges.release(area)
                        onCanceled: Edges.release(area)
                    }
                }
            }
        }
    }
    ListEdges { id: edges; list: flick }

    // a short list: no room to scroll, a label (no MouseArea) and space below it
    Flickable {
        id: shortList
        y: 520
        width: 480
        height: 260
        contentHeight: 120
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        Item { width: 480; height: 120 }
    }
    ListEdges { id: shortEdges; list: shortList }

    function find(item, name) {
        if (item.objectName === name) return item
        for (var i = 0; i < item.children.length; i++) {
            var r = find(item.children[i], name)
            if (r) return r
        }
        return null
    }

    TestCase {
        name: "ListEdges"
        when: windowShown

        function topMask() { return find(edges, "patchmanListEdgeTop") }
        function bottomMask() { return find(edges, "patchmanListEdgeBottom") }
        function init() {
            flick.cancelFlick()
            flick.contentY = 0
            edges.release()
            shortEdges.release()
            tryCompare(topMask(), "opacity", 0, 1000)
        }

        function test_1_placed_over_the_list() {
            compare(edges.x, flick.x); compare(edges.y, flick.y)
            compare(edges.width, flick.width); compare(edges.height, flick.height)
            verify(edges.z > flick.z)
            verify(!edges.enabled, "it never takes a touch")
            compare(Edges.of(find(root, "row0").children[0]), edges)
            compare(String(edges.topMask), "qrc:/ic_list_full_end_mask_upper.png")
            compare(String(edges.bottomMask), "qrc:/ic_list_full_end_mask_lower.png")
            verify(find(flick.contentItem, "patchmanListEdgesBehind") !== null, "an area behind the rows")
        }

        // at the top, a finger pulling down: the top mask fades in; lifted: it fades out
        function test_2_pull_at_the_top() {
            var row = find(root, "row1")
            mousePress(row, 200, 20)
            mouseMove(row, 200, 30)
            mouseMove(row, 200, 50)
            compare(edges.state, "TopEdgeOn")
            tryCompare(topMask(), "opacity", 1, 1000)
            compare(bottomMask().opacity, 0)
            verify(topMask().visible)
            mouseRelease(row, 200, 50)
            compare(edges.state, "EdgeOff")
            tryCompare(topMask(), "opacity", 0, 1000)
            verify(!topMask().visible)
        }

        // the list leaving the edge (scrolled on): the mask goes at once, without fading
        function test_3_leaving_the_edge() {
            var row = find(root, "row1")
            mousePress(row, 200, 20)
            mouseMove(row, 200, 50)
            tryCompare(topMask(), "opacity", 1, 1000)
            flick.contentY = 200
            verify(!flick.atYBeginning)
            compare(edges.state, "None")
            compare(topMask().opacity, 0)
            mouseRelease(row, 200, 50)
            compare(topMask().opacity, 0)
        }

        // at the bottom, a finger pulling up: the bottom mask
        function test_4_pull_at_the_bottom() {
            flick.contentY = flick.contentHeight - flick.height
            verify(flick.atYEnd)
            var row = find(root, "row11")
            mousePress(row, 200, 60)
            mouseMove(row, 200, 50)
            mouseMove(row, 200, 30)
            compare(edges.state, "BottomEdgeOn")
            tryCompare(find(edges, "patchmanListEdgeBottom"), "opacity", 1, 1000)
            compare(topMask().opacity, 0)
            mouseRelease(row, 200, 30)
            tryCompare(find(edges, "patchmanListEdgeBottom"), "opacity", 0, 1000)
        }

        // a list moving into its edge shows it until it stops there
        function test_5_moving_into_the_edge() {
            flick.contentY = 200
            flick.flick(0, 4000)
            tryVerify(function () { return flick.atYBeginning }, 3000)
            if (flick.movingVertically) compare(edges.state, "TopEdgeOn")
            tryVerify(function () { return !flick.movingVertically }, 3000)
            compare(edges.state, "EdgeOff")
            tryCompare(topMask(), "opacity", 0, 1000)
        }

        // a short list: the edge the finger pulls toward, from the room under it too
        function test_6_short_list() {
            verify(shortEdges.small)
            var behind = find(shortList.contentItem, "patchmanListEdgesBehind")
            verify(behind !== null)
            compare(behind.height, shortList.height)
            mousePress(shortList, 200, 200)       // under the content: the area behind it
            mouseMove(shortList, 200, 180)
            mouseMove(shortList, 200, 150)
            compare(shortEdges.state, "BottomEdgeOn")
            mouseMove(shortList, 200, 230)
            compare(shortEdges.state, "TopEdgeOn")
            mouseRelease(shortList, 200, 230)
            compare(shortEdges.state, "EdgeOff")
        }

        // a row outside any list with a glow: nothing happens
        function test_7_no_list() {
            var lone = Qt.createQmlObject('import QtQuick 2.3; Item { width: 10; height: 10 }', root)
            compare(Edges.of(lone), null)
            Edges.press(lone, 1); Edges.move(lone, 5); Edges.release(lone)
            lone.destroy()
        }
    }
}
