import QtQuick 2.3
import "qrc:/framework"

// Sony's All Songs screen (AllTrackView.qml) plus the search bar
TrackView {
    id: allTracks
    is_exist_initial_char: true
    Loader {
        anchors.fill: parent
        source: "ListSearch.qml"
        onLoaded: item.attach(allTracks, null, null)
    }
}
