import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "NetText.js" as Tn

// YouTube sign-in from a phone or computer
Rectangle {
    id: view
    objectName: "patchmanNetSignIn"
    property var net: null
    color: viewstyle.bgcolor.D1
    MouseArea { anchors.fill: parent }

    readonly property var pair: net && net.pair ? net.pair : ({})
    readonly property bool open: !!pair.active
    readonly property string step: pair.step || ""
    property bool wasSignedIn: false
    property bool changed: false
    // signed in and player prepared, show the account only
    readonly property bool settled: !!net && net.signInValid && !net.needPrepare && !open
    // page asked for since shown
    property bool asked: false

    function shown() {
        wasSignedIn = net.signedIn
        changed = false
        asked = false
        if (!settled) ask()
    }
    function ask() {
        asked = true
        net.signIn()
    }
    function hidden() {
        net.signInStop()
        changed = net.signedIn !== wasSignedIn || step === "done"
    }

    Column {
        x: 20
        y: 24
        width: 440
        spacing: 14

        SCmnLabel {
            width: parent.width
            wrapMode: Text.WordWrap
            text: (!view.net ? "" : view.net.signedIn && view.net.signInRefused && !view.open
                ? Tn.t("YouTube refused this sign-in (it may have expired). Sign in again on the page below.")
                : view.net.signedIn
                ? (view.net.account ? Tn.t("Signed in as %1.", view.net.account) : Tn.t("Signed in."))
                  + (view.net.needPrepare ? " " + Tn.t("YouTube updated its player: open the page below again to refresh it.") : "")
                : Tn.t("Sign in to YouTube so the Walkman can play when YouTube asks it to prove it is not a bot.")) + viewstyle.empty_string
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.M
            font.weight: Font.Light
        }

        SCmnLabel {
            objectName: "patchmanNetSignInSettled"
            width: parent.width
            wrapMode: Text.WordWrap
            visible: view.settled
            text: Tn.t("To sign in with another account, sign out first.") + viewstyle.empty_string
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }

        // Address and code (while the page is open)
        Column {
            width: parent.width
            spacing: 6
            visible: view.open
            SCmnLabel {
                width: parent.width
                wrapMode: Text.WordWrap
                text: Tn.t("On a phone or computer on the same Wi-Fi, open") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNetSignInUrl"
                width: parent.width
                wrapMode: Text.WrapAnywhere
                text: view.pair.url || ""
                color: viewstyle.textcolor.L1
                font.pixelSize: 30
                font.weight: Font.Normal
            }
            Item { width: 1; height: 8 }
            SCmnLabel {
                width: parent.width
                text: Tn.t("and enter this code") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNetSignInCode"
                width: parent.width
                text: (view.pair.code || "").replace(/(\d{3})(\d{3})/, "$1 $2")
                color: viewstyle.textcolor.L1
                font.pixelSize: 56
                font.weight: Font.Light
            }
        }

        // Status (or why it stopped)
        SCmnLabel {
            objectName: "patchmanNetSignInStatus"
            width: parent.width
            wrapMode: Text.WordWrap
            maximumLineCount: 4
            elide: Text.ElideRight
            visible: !view.settled && text.length > 0
            // pair.rs progress text is English, so translate via tm()
            text: (view.net && !view.net.online ? Tn.t("Connect to Wi-Fi to sign in.")
                : Tn.tm(view.pair.status) || (view.open || !view.asked ? "" : Tn.t("Opening…"))) + viewstyle.empty_string
            color: view.step === "error" ? "#ff8a80" : view.step === "done" ? viewstyle.textcolor.L1 : viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }

        SCmnLabel {
            width: parent.width
            wrapMode: Text.WordWrap
            visible: view.open && view.step !== "done"
            text: Tn.t("Keep this screen open until the page says it is done.") + viewstyle.empty_string
            color: viewstyle.textcolor.L3
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 24
        spacing: 14
        GeneralSimpleButton {
            objectName: "patchmanNetSignInAgain"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !view.open && !view.settled && !!view.net && view.net.online
            height: 58
            minimum_width: 300
            maximum_width: 300
            text: Tn.t(view.asked ? "Open the page again" : "Open the sign-in page") + viewstyle.empty_string
            text_size: viewstyle.textsize.M
            text_weight: Font.Light
            onClicked: view.ask()
        }
        GeneralSimpleButton {
            objectName: "patchmanNetSignOut"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !!view.net && view.net.signedIn
            height: 58
            minimum_width: 300
            maximum_width: 300
            text: Tn.t("Sign out") + viewstyle.empty_string
            text_size: viewstyle.textsize.M
            text_weight: Font.Light
            onClicked: view.net.signOut()
        }
    }
}
