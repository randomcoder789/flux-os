import QtQuick
import "../../"
import "../../components"
import "../../services"

// Flux bar clock: a small cozy clock face that ticks, with tidy digits.
// It is deliberately light: one 1 Hz timer, no shaders, no blur.
Item {
    id: clock
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForSize(Screen.width, Screen.height) }
    property string screenName: ""
    property var now: new Date()
    readonly property bool use12: SettingsService.clockFormat === "12"
    readonly property int hour: use12 ? ((now.getHours() % 12) || 12) : now.getHours()
    readonly property string hh: (hour < 10 ? "0" : "") + hour
    readonly property string mm: (now.getMinutes() < 10 ? "0" : "") + now.getMinutes()
    readonly property string dateLine: Time.format("ddd d MMM")
    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight
    width: implicitWidth
    height: implicitHeight

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: clock.now = new Date()
    }

    Row {
        id: row
        spacing: clock.theme.px(7)
        anchors.verticalCenter: parent.verticalCenter

        // Tiny clock face with tick marks and two hands.
        Item {
            id: face
            width: clock.theme.px(22)
            height: width
            anchors.verticalCenter: parent.verticalCenter
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: 1.5
                border.color: FluxTheme.accentColor
            }
            Rectangle {
                width: 2
                height: parent.height * 0.28
                radius: 1
                color: FluxTheme.text
                antialiasing: true
                x: parent.width / 2 - width / 2
                y: parent.height / 2 - height
                transformOrigin: Item.Bottom
                rotation: clock.now.getHours() * 30 + clock.now.getMinutes() * 0.5
            }
            Rectangle {
                width: 1.5
                height: parent.height * 0.40
                radius: 1
                color: FluxTheme.accent2Color
                antialiasing: true
                x: parent.width / 2 - width / 2
                y: parent.height / 2 - height
                transformOrigin: Item.Bottom
                rotation: clock.now.getMinutes() * 6
            }
            // Thin second hand: one small tick each second, like a quiet timer.
            Rectangle {
                width: 1
                height: parent.height * 0.44
                radius: 0.5
                color: FluxTheme.accentColor
                antialiasing: true
                x: parent.width / 2 - width / 2
                y: parent.height / 2 - height
                transformOrigin: Item.Bottom
                rotation: clock.now.getSeconds() * 6
            }
            Rectangle {
                width: 4; height: 4; radius: 2
                color: FluxTheme.text
                anchors.centerIn: parent
            }
        }

        Text {
            id: label
            anchors.verticalCenter: parent.verticalCenter
            text: (SettingsService.clockShowDate ? clock.dateLine + "  " : "") + clock.hh + (FluxTheme.animation ? ":" : " ") + clock.mm
            color: FluxTheme.text
            font.family: "JetBrainsMono Nerd Font"
            font.weight: Font.DemiBold
            font.features: { "tnum": 1 }
            font.pixelSize: clock.theme.fs(14)
        }
    }

    function openCalendar() {
        const here = clock.screenName !== "" ? clock.screenName : IpcManager.focusedScreenName()
        if (Popups.dashboardOpen && Popups.dashboardPage === "home" && Popups.dashboardScreen === here) {
            Popups.dashboardOpen = false
            return
        }
        Popups.closeAll()
        Popups.dashboardScreen = here
        Popups.dashboardPage = "home"
        Popups.dashboardOpen = true
    }

    Accessible.role: Accessible.Button
    Accessible.name: "Clock, " + clock.dateLine + ", " + clock.hh + " " + clock.mm + ". Open the calendar"
    Accessible.onPressAction: clock.openCalendar()

    HoverHandler { id: clockHov; cursorShape: Qt.PointingHandCursor }
    MouseArea {
        anchors.fill: parent
        onClicked: clock.openCalendar()
    }
    BarTooltip {
        target: clock
        text: KeybindService.hint("Calendar", "dashboard-home")
        shown: clockHov.hovered && !Popups.dashboardOpen
    }
}
