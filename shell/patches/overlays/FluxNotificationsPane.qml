import QtQuick
import "../services/"
import "../"
import "../components"

// Flux notification panel content. Same notification list as Rime, with the
// Flux focus timer and Do Not Disturb row at the top.
Item {
    id: root
    required property ThemeSet theme

    readonly property int bodyHeight: col.implicitHeight + theme.popupPadding * 2

    Column {
        id: col
        width: parent.width
        spacing: root.theme.px(6)
        FluxFocusBar {
            id: focusBar
            width: parent.width
            theme: root.theme
        }
        NotificationList {
            id: notifList
            width: parent.width
        }
    }
}
