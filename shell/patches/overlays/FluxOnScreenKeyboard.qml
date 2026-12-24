import QtQuick
import Quickshell
import Quickshell.Io
import "../"

// FluxOnScreenKeyboard — the Flux touch keyboard, styled to the active theme.
//
// Two ways to use it:
//  1. In-surface: give it a TextInput as `target` (lock screen, Flux dialogs).
//     Keys edit that input directly and Return emits submit().
//  2. Overlay (FluxKeyboardOverlay): no target. Keys type into the focused
//     app through /usr/local/bin/flux-keytype (wtype, Wayland virtual-keyboard).
//
// Rows: numbers, QWERTY, shift/caps, symbols layer, backspace, return, space,
// tab, arrow keys, hide, clipboard paste, emoji key (tap: emoji panel, long
// press: Flux AI wheel), microphone key (local dictation). 48 px keys,
// suggestion bar, key preview, drag grip, resize button, optional sound.
// Colours, radius (20) and fonts follow FluxTheme and change live.

Item {
    id: root

    property var target: null
    property bool shifted: false
    property bool caps: false
    property int page: 0            // 0 letters, 1 symbols
    property bool emojiOpen: false
    property bool floating: false
    property real dragX: 0
    property real dragY: 0
    property string typedWord: ""
    property string lastWord: ""
    property string statusText: ""
    property var accentKey: null    // { ch, list } while a long-press accent row is open

    signal submit()
    signal dismiss()

    readonly property string sizeName: String(FluxTheme.pref("keyboard.size", "medium"))
    readonly property real keyH: sizeName === "small" ? 42 : (sizeName === "large" ? 56 : 48)
    readonly property real keyW: 46
    readonly property real gap: 5
    readonly property bool soundOn: FluxTheme.pref("keyboard.sound", false) === true
    readonly property color keyColor: Qt.rgba(FluxTheme.surfaceSelected.r, FluxTheme.surfaceSelected.g, FluxTheme.surfaceSelected.b, 0.92)
    readonly property color keyActive: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.85)
    readonly property color fnColor: Qt.rgba(FluxTheme.surfaceHigh.r, FluxTheme.surfaceHigh.g, FluxTheme.surfaceHigh.b, 0.95)

    readonly property var numberRow: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    readonly property var row1: ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
    readonly property var row2: ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
    readonly property var row3: ["z", "x", "c", "v", "b", "n", "m"]
    readonly property var symbolRow1: ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""]
    readonly property var symbolRow2: ["#", "%", "+", "=", "?", "!", ",", "'", "_"]
    readonly property var emojiList: [
        "😀", "😂", "😊", "😍", "🤔", "😎", "😢", "😡", "👍", "👎",
        "👏", "🙏", "❤️", "🔥", "✨", "🎉", "✅", "❌", "⭐", "💡",
        "📁", "📷", "🎥", "🎵", "📝", "🔗", "⚙️", "🔒", "🔍", "⌨️"
    ]
    readonly property var dictWords: [
        "the", "and", "that", "have", "with", "this", "from", "they", "what", "when",
        "where", "which", "there", "their", "about", "would", "could", "should", "people",
        "because", "think", "really", "today", "tomorrow", "thanks", "please", "hello",
        "Flux", "Wi-Fi", "password", "screenshot", "keyboard", "settings", "before",
        "after", "again", "first", "need", "want", "know", "good", "great", "time",
        "work", "home", "school", "email", "photo", "video", "music", "download",
        "upload", "open", "close", "send", "share", "help", "back", "next", "done",
        "okay", "yes", "iPad", "iPhone", "Link", "Studio", "Shots", "captions"
    ]
    readonly property var nextWords: ({
        "the": ["same", "next", "file"], "i": ["am", "will", "can"], "to": ["the", "be", "my"],
        "a": ["new", "good", "photo"], "and": ["then", "the", "send"], "you": ["are", "can", "have"],
        "we": ["can", "will", "need"], "it": ["is", "was", "works"], "thanks": ["for", "a lot"],
        "can": ["you", "I", "we"], "my": ["iPad", "photo", "file"], "please": ["send", "open", "check"]
    })
    readonly property var accents: ({
        "a": ["á", "à", "ä", "â", "ã", "å"], "e": ["é", "è", "ë", "ê"], "i": ["í", "ì", "ï", "î"],
        "o": ["ó", "ò", "ö", "ô", "õ"], "u": ["ú", "ù", "ü", "û"], "n": ["ñ", "ń"],
        "c": ["ç", "ć"], "s": ["š", "ś"], "y": ["ý", "ÿ"], "z": ["ž", "ź"]
    })

    implicitWidth: pad.left + body.implicitWidth + pad.right
    implicitHeight: pad.top + body.implicitHeight + pad.bottom

    function typeInto(ch) {
        if (root.target) {
            if (root.target.enabled === false) return
            root.target.forceActiveFocus()
            root.target.insert(root.target.length, ch)
        } else {
            typerProc.command = ["/usr/local/bin/flux-keytype", ch]
            typerProc.running = true
        }
    }

    function specialKey(name) {
        if (root.target) {
            if (name === "BackSpace") {
                if (root.target.length === 0) return
                root.target.forceActiveFocus()
                root.target.remove(root.target.length - 1, root.target.length)
            }
            return
        }
        typerProc.command = ["/usr/local/bin/flux-keytype", "--key", name]
        typerProc.running = true
    }

    function clickSound() {
        if (!root.soundOn) return
        Quickshell.execDetached(["pw-play", "--volume=0.2", "/usr/share/sounds/freedesktop/stereo/button-pressed.ogg"])
    }

    function trackChar(ch) {
        if (/^[A-Za-z']$/.test(ch)) {
            root.typedWord = root.typedWord + ch
            root.accentKey = null
        } else if (ch === " ") {
            if (root.typedWord.length > 0) root.lastWord = root.typedWord
            root.typedWord = ""
        } else if (ch.length === 1) {
            root.typedWord = ""
        }
    }

    function insert(ch) {
        root.typeInto(ch)
        root.trackChar(ch)
        root.clickSound()
    }

    function backspace() {
        if (root.typedWord.length > 0) root.typedWord = root.typedWord.substring(0, root.typedWord.length - 1)
        root.specialKey("BackSpace")
        root.clickSound()
    }

    function suggestions() {
        var out = []
        var w = root.typedWord
        if (w.length > 0) {
            var low = w.toLowerCase()
            for (var i = 0; i < root.dictWords.length && out.length < 3; i++) {
                var d = root.dictWords[i]
                if (d.length > w.length && d.toLowerCase().indexOf(low) === 0) out.push(d)
            }
            var accentsFor = root.accents[low]
            if (out.length === 0 && accentsFor && accentsFor.length > 0) out = accentsFor.slice(0, 3)
        } else {
            var list = root.nextWords[String(root.lastWord).toLowerCase()]
            if (list) out = list.slice(0, 3)
        }
        return out
    }

    function acceptSuggestion(word) {
        var n = root.typedWord.length
        for (var i = 0; i < n; i++) root.specialKey("BackSpace")
        root.insert(word)
        if (word.length > 1) root.insert(" ")
        root.statusText = ""
    }

    function pasteClipboard() {
        pasteProc.running = true
    }

    function runDictation() {
        root.statusText = "Listening..."
        dictateProc.running = true
    }

    function openWheel() {
        root.statusText = "Flux AI wheel"
        Quickshell.execDetached(["/usr/local/bin/flux-ai-wheel"])
    }

    function press(k) {
        var a = k.a || ""
        switch (a) {
        case "shift":
            root.shifted = !root.shifted
            break
        case "caps":
            root.caps = !root.caps
            root.shifted = false
            break
        case "backspace":
            root.backspace()
            break
        case "space":
            root.insert(" ")
            break
        case "enter":
            if (root.target) {
                root.submit()
            } else {
                root.specialKey("Return")
            }
            root.clickSound()
            break
        case "tab":
            root.specialKey("Tab")
            break
        case "left":
            root.specialKey("Left")
            break
        case "right":
            root.specialKey("Right")
            break
        case "up":
            root.specialKey("Up")
            break
        case "down":
            root.specialKey("Down")
            break
        case "symbols":
            root.page = root.page === 0 ? 1 : 0
            break
        case "emoji":
            root.emojiOpen = !root.emojiOpen
            break
        case "paste":
            root.pasteClipboard()
            break
        case "mic":
            root.runDictation()
            break
        case "dismiss":
            root.dismiss()
            break
        case "size":
            var next = root.sizeName === "small" ? "medium" : (root.sizeName === "medium" ? "large" : "small")
            Quickshell.execDetached(["/usr/local/bin/flux-prefs", "set", "keyboard.size", next])
            root.statusText = "Keyboard size: " + next
            break
        case "accent":
            root.acceptSuggestion(k.t)
            break
        default:
            var s = (root.shifted || root.caps) && k.t.length === 1 ? k.t.toUpperCase() : k.t
            root.insert(s)
            if (root.shifted) root.shifted = false
        }
    }

    Process {
        id: typerProc
        command: []
        running: false
        stderr: StdioCollector {
            onStreamFinished: {
                var t = String(this.text).trim()
                if (t !== "") root.statusText = t
            }
        }
    }
    Process {
        id: pasteProc
        command: ["wl-paste", "--no-newline"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var t = String(this.text)
                if (t !== "") { root.target ? root.typeInto(t) : null; if (!root.target) { typerProc.command = ["/usr/local/bin/flux-keytype", t]; typerProc.running = true } }
                root.statusText = t !== "" ? "Pasted" : "Clipboard is empty"
            }
        }
        onExited: if (root.statusText === "") root.statusText = "Clipboard is empty"
    }
    Process {
        id: dictateProc
        command: ["/usr/local/bin/flux-dictate", "6"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var t = String(this.text).trim()
                if (t !== "") {
                    if (root.target) root.typeInto(t)
                    else { typerProc.command = ["/usr/local/bin/flux-keytype", t]; typerProc.running = true }
                    root.statusText = "Dictated"
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var t = String(this.text).trim()
                if (t !== "") root.statusText = t.split("\n")[0]
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, 0.96)
        border.width: 1
        border.color: FluxTheme.border
    }

    Item {
        id: pad
        anchors.fill: parent
        anchors.margins: 10

        Column {
            id: body
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: root.gap

            // ── Grip: suggestions, drag handle, status, size button ────────
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: root.gap

                Rectangle {
                    width: 64; height: 30; radius: 10
                    color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.9)
                    border.width: 1; border.color: FluxTheme.border
                    Text {
                        anchors.centerIn: parent
                        text: "⋮⋮"
                        color: FluxTheme.muted
                        font.pixelSize: 14
                    }
                    DragHandler {
                        id: grip
                        target: null
                        xAxis.enabled: true
                        yAxis.enabled: true
                        onActiveChanged: if (!active) {
                            root.dragX = Math.max(-root.width / 2 + 80, Math.min(root.width / 2 + 320, root.dragX + grip.centroid.scenePosition.x - grip.centroid.scenePressPosition.x))
                            root.dragY = Math.max(-240, Math.min(0, root.dragY + grip.centroid.scenePosition.y - grip.centroid.scenePressPosition.y))
                        }
                    }
                    HoverHandler { cursorShape: Qt.OpenHandCursor }
                }
                Repeater {
                    model: root.accentKey ? root.accentKey.list.slice(0, 4) : root.suggestions()
                    delegate: Rectangle {
                        required property string modelData
                        width: Math.max(54, sugLabel.implicitWidth + 24); height: 30; radius: 10
                        color: root.accentKey ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.3) : FluxTheme.surface
                        border.width: 1; border.color: FluxTheme.border
                        Text {
                            id: sugLabel
                            anchors.centerIn: parent
                            text: modelData
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 14
                        }
                        TapHandler { onTapped: root.acceptSuggestion(modelData) }
                    }
                }
                Text {
                    height: 30
                    verticalAlignment: Text.AlignVCenter
                    text: root.statusText !== "" ? root.statusText : (root.caps ? "CAPS" : (root.shifted ? "Shift" : "Flux keyboard"))
                    color: root.statusText !== "" ? FluxTheme.accentColor : FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, 150)
                }
                Rectangle {
                    width: 40; height: 30; radius: 10
                    color: root.fnColor
                    border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "⤢"; color: FluxTheme.text; font.pixelSize: 16 }
                    TapHandler { onTapped: root.press({ a: "size" }) }
                }
            }

            // ── Key rows ────────────────────────────────────────────────────
            Repeater {
                model: root.page === 0
                    ? [root.numberRow, root.row1, root.row2, root.row3]
                    : [root.symbolRow1, root.symbolRow2, root.row3]
                delegate: Row {
                    required property var modelData
                    required property int index
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: root.gap

                    // Shift, caps and backspace around the last letter row.
                    Rectangle {
                        visible: root.page === 0 && index === 3
                        width: 64; height: root.keyH; radius: 12
                        color: root.shifted || root.caps ? root.keyActive : root.fnColor
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: root.caps ? "⇪" : "⇧"; color: root.shifted || root.caps ? FluxTheme.onAccent : FluxTheme.text; font.pixelSize: 20; font.bold: true }
                        TapHandler {
                            onTapped: root.press({ a: root.caps ? "caps" : "shift" })
                            onLongPressed: root.press({ a: "caps" })
                        }
                    }
                    Repeater {
                        model: modelData
                        delegate: Rectangle {
                            id: key
                            required property string modelData
                            readonly property string lower: modelData.toLowerCase()
                            readonly property bool isLetter: /^[a-z]$/.test(lower)
                            readonly property string shown: root.page === 0 && isLetter && (root.shifted || root.caps) ? lower.toUpperCase() : modelData
                            width: root.keyW; height: root.keyH; radius: 12
                            color: keyTap.pressed ? root.keyActive : root.keyColor
                            border.width: 1
                            border.color: root.accentKey && root.accentKey.ch === lower ? FluxTheme.accentColor : FluxTheme.border
                            scale: keyTap.pressed ? 0.94 : 1.0
                            Behavior on scale { enabled: FluxTheme.animation; NumberAnimation { duration: 60 } }

                            // Key preview popup above the key while pressed.
                            Rectangle {
                                visible: keyTap.pressed && key.shown.length === 1
                                z: 20
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: -height - 4
                                width: Math.max(34, preview.implicitWidth + 16); height: 34; radius: 10
                                color: FluxTheme.accentColor
                                border.width: 1; border.color: FluxTheme.surface
                                Text { id: preview; anchors.centerIn: parent; text: key.shown; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 20; font.bold: true }
                            }
                            Text {
                                anchors.centerIn: parent
                                text: key.shown
                                color: keyTap.pressed ? FluxTheme.onAccent : FluxTheme.text
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.themeSize(key.shown.length > 1 ? 13 : 20)
                                font.bold: true
                            }
                            TapHandler {
                                id: keyTap
                                onTapped: root.press({ t: key.modelData })
                                onLongPressed: {
                                    var list = root.accents[key.lower]
                                    if (list && list.length > 0) { root.accentKey = { ch: key.lower, list: list }; root.statusText = "" }
                                }
                            }
                        }
                    }
                    Rectangle {
                        visible: root.page === 0 && index === 3
                        width: 64; height: root.keyH; radius: 12
                        color: keyTap2.pressed ? root.keyActive : root.fnColor
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: "⌫"; color: FluxTheme.text; font.pixelSize: 20 }
                        TapHandler { id: keyTap2; onTapped: root.backspace() }
                    }
                }
            }

            // ── Function row: ?123, emoji, space, ., return ─────────────────
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: root.gap
                Rectangle {
                    width: 62; height: root.keyH; radius: 12
                    color: root.page === 1 ? root.keyActive : root.fnColor
                    border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: root.page === 0 ? "?123" : "ABC"; color: root.page === 1 ? FluxTheme.onAccent : FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 13 }
                    TapHandler { onTapped: root.press({ a: "symbols" }) }
                }
                Rectangle {
                    width: 56; height: root.keyH; radius: 12
                    color: emojiTap.pressed ? root.keyActive : root.fnColor
                    border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "☺"; color: FluxTheme.text; font.pixelSize: 20 }
                    TapHandler {
                        id: emojiTap
                        onTapped: root.press({ a: "emoji" })
                        onLongPressed: root.openWheel()
                    }
                }
                Rectangle {
                    width: 224; height: root.keyH; radius: 12
                    color: spaceTap.pressed ? root.keyActive : root.keyColor
                    border.width: 1; border.color: FluxTheme.border
                    Text { anchors.centerIn: parent; text: "space"; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 12 }
                    TapHandler { id: spaceTap; onTapped: root.press({ a: "space" }) }
                }
                Repeater {
                    model: root.page === 0 ? [".", ",", "?"] : ["<", ">", "~"]
                    delegate: Rectangle {
                        required property string modelData
                        width: root.keyW; height: root.keyH; radius: 12
                        color: dotTap.pressed ? root.keyActive : root.keyColor
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 19; font.bold: true }
                        TapHandler { id: dotTap; onTapped: root.press({ t: modelData }) }
                    }
                }
                Rectangle {
                    width: 64; height: root.keyH; radius: 12
                    color: retTap.pressed ? root.keyActive : Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.28)
                    border.width: 1; border.color: FluxTheme.accentColor
                    Text { anchors.centerIn: parent; text: "⏎"; color: FluxTheme.text; font.pixelSize: 20 }
                    TapHandler { id: retTap; onTapped: root.press({ a: "enter" }) }
                }
            }

            // ── Utility row: tab, arrows, paste, mic, hide ──────────────────
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: root.gap
                Repeater {
                    model: [
                        { t: "tab", a: "tab", w: 66 },
                        { t: "←", a: "left", w: 48 }, { t: "↑", a: "up", w: 48 },
                        { t: "↓", a: "down", w: 48 }, { t: "→", a: "right", w: 48 },
                        { t: "Paste", a: "paste", w: 64 },
                        { t: "Mic", a: "mic", w: 58 },
                        { t: "Hide", a: "dismiss", w: 66 }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: modelData.w; height: Math.max(44, root.keyH - 2); radius: 12
                        color: utilTap.pressed ? root.keyActive : root.fnColor
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: modelData.t; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: modelData.t.length > 1 ? 13 : 18 }
                        TapHandler { id: utilTap; onTapped: root.press(modelData) }
                    }
                }
            }

            // ── Emoji panel ─────────────────────────────────────────────────
            Flow {
                visible: root.emojiOpen
                anchors.horizontalCenter: parent.horizontalCenter
                width: 505
                spacing: root.gap
                Repeater {
                    model: root.emojiList
                    delegate: Rectangle {
                        required property string modelData
                        width: 44; height: 44; radius: 10
                        color: emojiKeyTap.pressed ? root.keyActive : root.keyColor
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: modelData; font.pixelSize: 22 }
                        TapHandler {
                            id: emojiKeyTap
                            onTapped: { root.insert(modelData); root.emojiOpen = false }
                        }
                    }
                }
            }
        }
    }

    function themeSize(v) {
        return Math.round(v * (root.sizeName === "small" ? 0.9 : (root.sizeName === "large" ? 1.12 : 1.0)) * FluxTheme.fontScale)
    }
}
