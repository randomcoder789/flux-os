/* Flux OS installer slideshow.
 * Shown by Calamares while the system is written to the disk.
 * Uses only QtQuick and the Calamares presentation classes, so it needs
 * no extra QML modules. Colours match the Flux palette.
 */
import QtQuick 2.5
import calamares.slideshow 1.0

Presentation
{
    id: presentation
    titleColor: "#6ea8ff"
    textColor: "#eaf0fb"
    fontFamily: "DejaVu Sans"

    Rectangle {
        anchors.fill: parent
        color: "#101624"
    }

    function nextSlide() {
        presentation.goToNextSlide();
    }

    Timer {
        id: advanceTimer
        interval: 8000
        running: presentation.activatedInCalamares
        repeat: true
        onTriggered: nextSlide()
    }

    Slide {
        Image {
            id: fluxLogo
            source: "logo.png"
            width: 112
            height: 112
            fillMode: Image.PreserveAspectFit
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
        }
        Text {
            anchors.horizontalCenter: fluxLogo.horizontalCenter
            anchors.top: fluxLogo.bottom
            anchors.topMargin: 24
            text: qsTr("Flux OS is installing")
            color: "#eaf0fb"
            font.pixelSize: parent.baseFontSize * 1.3
            font.bold: true
            horizontalAlignment: Text.Center
        }
        Text {
            anchors.horizontalCenter: fluxLogo.horizontalCenter
            anchors.top: fluxLogo.bottom
            anchors.topMargin: parent.baseFontSize * 1.3 + 44
            width: parent.width
            text: qsTr("Your files are copied to the disk now.\nKeep the PC plugged in and do not turn it off.")
            color: "#c9d7ef"
            font.pixelSize: parent.baseFontSize
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.Center
        }
    }

    Slide {
        title: qsTr("Made for touch")
        content: [
            qsTr("After the restart you get the Flux desktop."),
            qsTr("Tap, swipe and use the on-screen keyboard."),
            qsTr("Your apps are installed already. No internet is needed.")
        ]
    }

    Slide {
        title: qsTr("Help is close by")
        content: [
            qsTr("Help: the short handbook and fix steps."),
            qsTr("Flux Link: send files between the PC and your iPad."),
            qsTr("Flux Compute: let your iPad share batch jobs with the PC.")
        ]
    }

    Slide {
        title: qsTr("Windows stays as it is")
        content: [
            qsTr("Only the disk space you chose is used for Flux OS."),
            qsTr("Your Windows files and boot entries are kept."),
            qsTr("When the install is done, press Restart.")
        ]
    }

    function onActivate() {
        presentation.currentSlide = 0;
    }

    function onLeave() {
    }
}
