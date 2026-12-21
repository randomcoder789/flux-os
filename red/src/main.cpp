#include "redwindow.h"
#include "flux_theme.h"

#include <QApplication>
#include <QCoreApplication>

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-red"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    app.setDesktopFileName(QStringLiteral("flux-red"));
    flux::theme::apply(app, QStringLiteral("red"));
    flux::red::RedWindow window;
    window.show();
    return app.exec();
}
