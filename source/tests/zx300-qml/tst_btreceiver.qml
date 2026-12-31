import QtQuick 2.3
import QtTest 1.0
import "../../targets/nw-zx300/ui/i18n/Tr.js" as Tr

// BT receiver panel test (ui/btrx/BtReceiverPanel.qml)
Rectangle {
    id: screen
    width: 480
    height: 662                // the receiver screen on the player
    color: "black"
    property int state_type: 3
    property string main_button_title: "Disconnect"
    property string connected_device_name: "Pixel 9"
    property string connection_codec_name: "LDAC"
    property var viewstyle: ({empty_string: ""})

    Item {
        id: titleArea
        property string titleText: "Bluetooth Receiver"
        width: parent.width
        height: 88
    }
    Image {
        id: mainImage
        anchors.top: titleArea.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        source: "stub-btreceiver.png"
        // Stand-in for Sony's connection picture (300 px, no size set by Sony)
    }
    Text {
        id: codec
        anchors.top: mainImage.bottom
        anchors.topMargin: 10
        height: 26
        text: screen.connection_codec_name
    }
    Text {
        id: device
        anchors.top: codec.bottom
        anchors.topMargin: 40
        height: 40
        elide: Text.ElideRight
        font.pixelSize: 32
        text: screen.connected_device_name
    }
    Item {
        id: mainButton
        property int minimum_width: 440
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 14
        anchors.horizontalCenter: parent.horizontalCenter
        width: 440
        height: 62
    }
    Item {
        // Image as Qt 5.3 leaves it after PreserveAspectFit
        id: qt53Image
        visible: false
        property int fillMode: Image.Stretch
        property url source: "stub-stand-in.png"
        property size sourceSize: Qt.size(300, 300)
    }
    Loader {
        id: hook
        anchors.fill: parent
        source: "../../targets/nw-zx300/ui/btrx/BtReceiverPanel.qml"
        onLoaded: item.attach(parent)
    }

    TestCase {
        name: "BtReceiverPanel"
        when: windowShown
        property var p: hook.item
        readonly property string dir: "file:///tmp/patchman-btrx-test"
        function child(name) { return findChild(p, name) }
        function state(extra) {
            var s = {version: 1, avrcp: 2, avsnk: 4, play: 1, length: 200000, position: 50000, volume: 64,
                     absVolume: true, track: 1, title: "Blue Train", artist: "John Coltrane", album: "Blue Train"}
            for (var k in extra) s[k] = extra[k]
            return s
        }
        function readFile(url) {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", url, false)
            xhr.send()
            return xhr.responseText
        }
        // Panel writes one command per file, async: wait for it
        function command(expected) {
            tryVerify(function () { return readFile(p.commandUrl + "." + p.seq) === expected + "\n" }, 2000, "command " + expected)
        }
        function writeFile(url, text) {
            var xhr = new XMLHttpRequest()
            xhr.open("PUT", url, false)
            xhr.send(text)
        }
        function init() {
            p.commandUrl = dir + "-cmd"
            p.stateUrl = dir + ".json"
            screen.state_type = 3
            p.info = ({})
            p.readAt = 0
            p.pendingPlay = -1
            p.lastWatch = Date.now() + 600000                // no periodic "watch" during a test
        }

        // Finds Sony's items
        function test_found_sony_items() {
            compare(p.titleArea, titleArea)
            compare(p.mainImage, mainImage)
            compare(p.deviceLabel, device)
            compare(p.mainButton, mainButton)
        }
        // Hidden without a link
        function test_hidden_without_link() {
            verify(!p.shown)
            verify(!child("patchmanBtReceiverLower").visible)
            compare(mainImage.height, 300)                 // Sony's layout untouched
            p.applyState(state({avrcp: 1}))
            verify(!p.shown)
        }
        // File written a while ago: position from then to now
        function test_position_from_an_older_file() {
            p.applyState(state({ play: 1, position: 10000, length: 200000, at: Date.now() - 30000 }))
            verify(Math.abs(p.position - 40000) < 500, p.position)
            p.applyState(state({ play: 2, position: 10000, length: 200000, at: Date.now() - 30000 }))
            compare(p.position, 10000)
        }
        // Splits the screen when linked
        function test_splits_when_linked() {
            p.applyState(state({}))
            verify(p.shown)
            var lower = child("patchmanBtReceiverLower")
            verify(lower.visible)
            compare(p.middle, 662 - 4 - 316)                  // the controls at their full size
            compare(titleArea.height, 54)                     // no space around the title's button
            compare(lower.y, p.middle)
            // Sony's content fits above the divider, its button too
            compare(device.anchors.topMargin, 8)
            verify(device.y + device.height <= mainButton.y - 16 + 0.5, "device name above button")
            compare(mainButton.y + mainButton.height, p.middle - 14)
            compare(mainImage.height, p.imageHeight)
            compare(mainImage.fillMode, Image.PreserveAspectFit)
            // Restored when the link drops
            screen.state_type = 1
            verify(!p.shown)
            compare(titleArea.height, 88)
            compare(device.anchors.topMargin, 40)
            compare(mainButton.anchors.bottomMargin, 14)
        }
        // Low screen: the picture keeps its least room, the lower part shrinks
        function test_low_screen() {
            screen.height = 560
            p.applyState(state({}))
            compare(p.middle, 54 + 186 + 48)
            verify(child("patchmanBtReceiverLower").u < 1)
            screen.height = 662
            compare(child("patchmanBtReceiverLower").u, 1)
        }
        // Walkman picture bands: only the Walkman and waves, one scale (max 80%)
        function test_walkman_picture_bands() {
            mainImage.source = Qt.resolvedUrl("stub-btreceiver-378.png")
            tryCompare(mainImage, "status", Image.Ready)
            mainButton.visible = false                        // Sony hides it while connected
            p.applyState(state({}))
            verify(p.bandMode)
            var picture = child("patchmanBtReceiverPicture")
            verify(picture.visible)
            compare(mainImage.opacity, 0)                     // Sony's image keeps its place for the labels
            compare(mainImage.height, p.imageHeight)
            compare(picture.y, mainImage.y)
            compare(p.bandScale, p.maxBandScale)              // 80% with the controls at their full size
            compare(mainImage.anchors.topMargin, p.imageTopMargin)
            // Room for more: still 80%, centred
            screen.height = 800
            compare(p.bandScale, p.maxBandScale)
            verify(p.imageTopMargin > 0, "group centred above the divider")
            screen.height = 662
            verify(device.y + device.height <= p.middle, "name above the divider")
            screen.state_type = 1
            compare(mainImage.opacity, 1)
            verify(!picture.visible)
            mainButton.visible = true
            mainImage.source = Qt.resolvedUrl("stub-btreceiver.png")
            screen.state_type = 3
        }
        // Rows of the lower part: room between them, none past the end
        function test_lower_rows_have_room() {
            mainButton.visible = false
            p.applyState(state({}))
            var lower = child("patchmanBtReceiverLower")
            compare(lower.u, 1)
            function top(name) { return child(name).mapToItem(lower, 0, 0).y }
            function bottom(name) { return top(name) + child(name).height }
            verify(top("patchmanBtReceiverProgress") - bottom("patchmanBtReceiverArtist") >= 12, "artist to times")
            verify(top("patchmanBtReceiverPlay") - bottom("patchmanBtReceiverProgress") >= 10, "seek bar to buttons")
            verify(top("patchmanBtReceiverVolume") - bottom("patchmanBtReceiverPlay") >= 0, "buttons to volume")
            verify(bottom("patchmanBtReceiverVolume") <= lower.height, "volume above the end")
            mainButton.visible = true
        }
        // Picture keeps its own size after the fill mode goes back
        function test_sony_picture_own_size_after() {
            mainImage.source = Qt.resolvedUrl("stub-btreceiver-378.png")
            tryCompare(mainImage, "status", Image.Ready)
            p.applyState(state({}))
            verify(p.shown)
            compare(mainImage.fillMode, Image.PreserveAspectFit)
            mainImage.source = Qt.resolvedUrl("stub-btreceiver.png")   // Sony's stand-by picture
            tryCompare(mainImage, "status", Image.Ready)
            screen.state_type = 1
            verify(!p.shown)
            compare(mainImage.fillMode, Image.Stretch)
            compare(mainImage.width, 300)
            compare(mainImage.height, 300)
            mainImage.source = Qt.resolvedUrl("stub-btreceiver-378.png")   // and the next picture is its size
            tryCompare(mainImage, "status", Image.Ready)
            compare(mainImage.width, 480)
            compare(mainImage.height, 378)
            mainImage.source = Qt.resolvedUrl("stub-btreceiver.png")
            tryCompare(mainImage, "status", Image.Ready)
            screen.state_type = 3
            // Stand-in with Qt 5.3's leftover implicit size
            p.mainImage = qt53Image
            p.applyState(state({}))
            verify(p.shown)
            compare(qt53Image.fillMode, Image.PreserveAspectFit)
            screen.state_type = 1
            verify(!p.shown)
            qt53Image.implicitWidth = 123
            qt53Image.implicitHeight = 45
            compare(qt53Image.fillMode, Image.Stretch)
            compare(qt53Image.width, 300)
            compare(qt53Image.height, 300)
            p.mainImage = mainImage
            screen.state_type = 3
        }
        // "Not provided" title
        function test_not_provided_title() {
            p.applyState(state({title: "Not Provided"}))
            compare(child("patchmanBtReceiverTitle").text, "No track information")
        }
        // Sony's language change: a signal, the text itself stays ""
        function test_follows_the_language() {
            p.applyState(state({title: ""}))
            compare(child("patchmanBtReceiverTitle").text, "No track information")
            Tr.force("zh_TW")
            screen.viewstyle = {empty_string: ""}
            compare(child("patchmanBtReceiverTitle").text, "沒有歌曲資訊")
            compare(child("patchmanBtReceiverVolumeLabel").text, "手機音量")
            Tr.force("")
            screen.viewstyle = {empty_string: ""}
        }
        // Track info and time
        function test_track_info_and_time() {
            p.applyState(state({}))
            compare(child("patchmanBtReceiverTitle").text, "Blue Train")
            compare(child("patchmanBtReceiverArtist").text, "John Coltrane  ·  Blue Train")
            verify(child("patchmanBtReceiverProgress").visible)
            compare(p.clock(p.length), "3:20")
            compare(p.clock(3723000), "1:02:03")
            var level = child("patchmanBtReceiverVolumeLevel")
            compare(level.width, 160 * 64 / 127)
            verify(child("patchmanBtReceiverVolumeBar").visible)
            // Phone that never reports its level: label and -/+ keys only
            p.applyState(state({volume: -1, absVolume: false}))
            verify(!child("patchmanBtReceiverVolumeBar").visible)
            verify(child("patchmanBtReceiverVolUp").visible && child("patchmanBtReceiverVolDown").visible)
            compare(child("patchmanBtReceiverVolumeLabel").anchors.verticalCenterOffset, 0)
            p.applyState(state({title: "", artist: "", album: "", length: 0}))
            compare(child("patchmanBtReceiverTitle").text, "No track information")
            verify(!child("patchmanBtReceiverProgress").visible)
        }
        // Controls write commands
        function test_controls_write_commands() {
            p.applyState(state({}))
            mouseClick(child("patchmanBtReceiverPlay"))
            verify(!p.playing)                               // optimistic until the bridge reports
            command("pause")
            mouseClick(child("patchmanBtReceiverNext"))
            command("next")
            mouseClick(child("patchmanBtReceiverPrev"))
            command("prev")
            mouseClick(child("patchmanBtReceiverVolUp"))
            command("volup")
            mouseClick(child("patchmanBtReceiverVolDown"))
            command("voldown")
            p.applyState(state({play: 2}))
            verify(!p.playing)
            mouseClick(child("patchmanBtReceiverPlay"))
            command("play")
        }
        // Position shown only: no touches, no seek
        function test_position_without_seek() {
            p.applyState(state({length: 200000, position: 50000, play: 2}))
            var bar = findChild(p, "patchmanBtReceiverProgress")
            verify(bar.visible)
            compare(bar.children[0].text, "0:50")
            compare(bar.children[1].text, "3:20")
            compare(findChild(p, "patchmanBtReceiverSeek"), null)
            compare(findChild(p, "patchmanBtReceiverSeekRefused"), null)
            var before = p.seq
            mouseClick(bar, bar.width * 0.75, 33)
            compare(p.seq, before, "no command")
            p.applyState(state({length: 200000, position: 90000, play: 2, seeking: true, seekRefused: true}))
            compare(p.shownPosition, 90000)
            compare(bar.children[0].text, "1:30")
        }
        // No commands without the bridge
        function test_no_commands_without_bridge() {
            var before = p.seq
            p.send("play")                                   // bridge never answered: nothing written
            compare(p.seq, before)
            compare(p.outbox.length, 0)
        }
        // Reads the bridge's state file
        function test_reads_bridge_state_file() {
            writeFile(p.stateUrl, JSON.stringify(state({title: "From file"})))
            p.readState()
            tryCompare(p, "shown", true, 2000)
            compare(child("patchmanBtReceiverTitle").text, "From file")
        }
        // Stale state hides the panel
        function test_stale_state_hides_panel() {
            p.applyState(state({}))
            p.now = p.readAt + 6000                          // bridge stopped answering
            verify(!p.shown)
        }
    }
}
