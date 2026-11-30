import QtQuick 2.3
// Stand-in for Sony's SpectrumAnalyzer.qml (keeps the last 300 frames)
Item {
    id: base
    property var spectrumIndexList: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
    property var peakholdIndexList: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
    property int frames: 0
    property var history: []
    width: 480
    height: 24
    function frameUpdate(arg_spectrum, arg_peakhold) {
        spectrumIndexList = arg_spectrum
        peakholdIndexList = arg_peakhold
        frames++
        history.push({ bars: arg_spectrum.slice(0), peaks: arg_peakhold.slice(0) })
        if (history.length > 300) history.shift()
    }
    Row {
        id: bars
        anchors.horizontalCenter: parent.horizontalCenter
        Repeater {
            model: 12
            Item {
                width: 38
                height: 310
                clip: true
                Rectangle {
                    width: parent.width
                    height: parent.height
                    color: index === 11 ? "#c0a565" : "#ffffff"
                    opacity: index === 11 ? 1 : 0.6
                    y: Math.min(31, Math.max(0, base.spectrumIndexList[index])) * 10
                }
            }
        }
    }
    Item { y: 310; width: 480; height: 24 }
}
