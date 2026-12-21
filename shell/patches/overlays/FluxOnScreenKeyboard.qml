import QtQuick
import "../"

// FluxOnScreenKeyboard — a small password keyboard drawn INSIDE the shell.
//
// The lock screen is a native wl_session_lock surface. A separate layer-shell
// keyboard (wvkbd) cannot be drawn above it, so touch-only unlock needs keys
// in this surface. The component only edits the TextInput it is given and
// emits submit(); PAM remains the only unlock path.

Item {
    id: root

    property var target: null
    property bool shifted: false

    signal submit()
    signal dismiss()

    readonly property var row1: [
        { t: "q", s: "Q" }, { t: "w", s: "W" }, { t: "e", s: "E" }, { t: "r", s: "R" },
        { t: "t", s: "T" }, { t: "y", s: "Y" }, { t: "u", s: "U" }, { t: "i", s: "I" },
        { t: "o", s: "O" }, { t: "p", s: "P" }
    ]
    readonly property var row2: [
        { t: "a", s: "A" }, { t: "s", s: "S" }, { t: "d", s: "D" }, { t: "f", s: "F" },
        { t: "g", s: "G" }, { t: "h", s: "H" }, { t: "j", s: "J" }, { t: "k", s: "K" },
        { t: "l", s: "L" }
    ]
    readonly property var row3: [
        { t: "z", s: "Z" }, { t: "x", s: "X" }, { t: "c", s: "C" }, { t: "v", s: "V" },
        { t: "b", s: "B" }, { t: "n", s: "N" }, { t: "m", s: "M" },
        { t: "⇧", a: "shift", w: 68 }, { t: "⌫", a: "backspace", w: 68 }
    ]
    readonly property var row4: [
        { t: "123", a: "symbols", w: 68 }, { t: "!@#", a: "symbols2", w: 68 },
        { t: "space", a: "space", w: 230 }, { t: ".", s: ".", w: 52 },
        { t: "return", a: "enter", w: 104 }
    ]
    readonly property var symbolRow1: [
        { t: "1" }, { t: "2" }, { t: "3" }, { t: "4" }, { t: "5" },
        { t: "6" }, { t: "7" }, { t: "8" }, { t: "9" }, { t: "0" }
    ]
    readonly property var symbolRow2: [
        { t: "-" }, { t: "/" }, { t: ":" }, { t: ";" }, { t: "(" },
        { t: ")" }, { t: "$" }, { t: "&" }, { t: "@" }, { t: "\"" }
    ]
    readonly property var symbolRow3: [
        { t: "#" }, { t: "%" }, { t: "+" }, { t: "=" }, { t: "?" },
        { t: "!" }, { t: "," }, { t: "'" }, { t: "_" },
        { t: "⌫", a: "backspace", w: 68 }
    ]
    property int page: 0   // 0 letters, 1 symbols, 2 more symbols

    implicitWidth: 620
    implicitHeight: pad.top + keyRows.implicitHeight + pad.bottom
    visible: true

    function insert(ch) {
        if (!root.target || root.target.enabled === false) return
        root.target.forceActiveFocus()
        root.target.insert(root.target.length, ch)
    }

    function press(k) {
        switch (k.a) {
        case "shift":
            root.shifted = !root.shifted
            break
        case "backspace":
            if (!root.target || root.target.length === 0) return
            root.target.forceActiveFocus()
            root.target.remove(root.target.length - 1, root.target.length)
            break
        case "space":
            root.insert(" ")
            break
        case "enter":
            root.submit()
            break
        case "symbols":
            root.page = 1
            break
        case "symbols2":
            root.page = 2
            break
        case "letters":
            root.page = 0
            break
        case "dismiss":
            root.dismiss()
            break
        default:
            var s = (root.shifted && k.s) ? k.s : k.t
            root.insert(s)
            if (root.shifted) root.shifted = false
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.px(18)
        color: Qt.rgba(Theme.background.r, Theme.background.g, Theme.background.b, 0.82)
        border.width: 1
        border.color: Theme.border
    }

    Item {
        id: pad
        anchors.fill: parent
        anchors.margins: Theme.px(10)
    }

    Column {
        id: keyRows
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Theme.px(10)
        spacing: Theme.px(6)

        Repeater {
            model: root.page === 0 ? [root.row1, root.row2, root.row3, root.row4]
                 : root.page === 1 ? [root.symbolRow1, root.symbolRow2, root.symbolRow3]
                 : [root.symbolRow1, root.symbolRow2, root.symbolRow3]
            delegate: Row {
                required property var modelData
                spacing: Theme.px(5)
                Repeater {
                    model: modelData
                    delegate: Rectangle {
                        required property var modelData
                        width: Theme.px(modelData.w !== undefined ? modelData.w : 52)
                        height: Theme.px(46)
                        radius: Theme.px(10)
                        color: keyTap.pressed
                            ? Theme.active
                            : Qt.rgba(Theme.surfaceSelected.r, Theme.surfaceSelected.g, Theme.surfaceSelected.b, 0.9)
                        border.width: 1
                        border.color: Theme.border
                        Text {
                            anchors.centerIn: parent
                            text: root.page === 0 && modelData.t.length === 1
                                  ? (root.shifted ? (modelData.s || modelData.t) : modelData.t)
                                  : modelData.t
                            color: Theme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: Theme.fs(modelData.t.length > 1 ? 14 : 20)
                            font.bold: true
                        }
                        TapHandler {
                            id: keyTap
                            onTapped: root.press(modelData)
                        }
                    }
                }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.px(5)
            Rectangle {
                width: Theme.px(220); height: Theme.px(40); radius: Theme.px(10)
                color: Qt.rgba(Theme.surfaceSelected.r, Theme.surfaceSelected.g, Theme.surfaceSelected.b, 0.75)
                border.width: 1; border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: root.page === 0 ? "Symbols" : "Letters"
                    color: Theme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: Theme.fs(14)
                }
                TapHandler { onTapped: root.page = root.page === 0 ? 1 : 0 }
            }
            Rectangle {
                width: Theme.px(100); height: Theme.px(40); radius: Theme.px(10)
                color: Qt.rgba(Theme.surfaceSelected.r, Theme.surfaceSelected.g, Theme.surfaceSelected.b, 0.75)
                border.width: 1; border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: "Hide"
                    color: Theme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: Theme.fs(14)
                }
                TapHandler { onTapped: root.dismiss() }
            }
        }
    }
}
