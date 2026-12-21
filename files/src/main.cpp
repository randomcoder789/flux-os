#include "filewindow.h"
#include "flux_theme.h"

#include <QApplication>
#include <QDir>
#include <QStringList>
#include <QTextStream>
#include <QCoreApplication>

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-files"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    app.setDesktopFileName(QStringLiteral("flux-files"));
    flux::theme::apply(app, QStringLiteral("files"));

    QString start = QDir::homePath();
    const QStringList args = QCoreApplication::arguments();
    if (args.size() > 1 && !args.at(1).startsWith(QLatin1Char('-')))
        start = args.at(1);
    else if (args.size() > 1 && args.at(1) == QStringLiteral("--help")) {
        QTextStream(stdout) << "Usage: flux-files [folder-or-file]\n";
        return 0;
    }

    FileWindow window(start);
    window.show();
    return app.exec();
}
