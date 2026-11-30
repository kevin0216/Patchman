import QtQuick 2.3
// Stand-in for Sony's player metadata area (0x6315a1)
Item {
    property bool compactMetadata: false
    property string playTitle
    property string artistName
    property string albumName
    property real totalPlaybackTime
    property real currentlyPlayingTime
    property bool modeHiRes
    property bool isTitleMarquee
    property int lyrics_status
    property int totalPlayTrackNum
    property int currentryPlayTrackNum
    property var swipeSelector
    signal pressed()
    signal released(int time)
    signal playEnded()
    function resetScrubBarValue() {}
    width: 480
    height: compactMetadata ? 46 + 20 + 11 + 47 + 5 + 37 + 0 + 17 : 38 + 6 + 11 + 47 + 3 + 37 + 37
}
