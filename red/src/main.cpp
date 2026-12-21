#include "redwindow.h"

#include <QApplication>

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-red"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    app.setDesktopFileName(QStringLiteral("flux-red"));
    flux::red::RedWindow window;
    window.show();
    return app.exec();
}
