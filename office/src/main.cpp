#include "app.h"
#include "flux_theme.h"
#include <QApplication>
#include <QStringList>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("Flux Office"));
    QApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QApplication::setOrganizationName(QStringLiteral("Flux"));

    flux::theme::apply(app, QStringLiteral("office"));
    flux::AppWindow window;
    window.show();
    QStringList args = QApplication::arguments();
    for (int i = 1; i < args.size(); ++i) {
        if (args[i].startsWith(QLatin1Char('-'))) continue;
        window.openFile(args[i]);
        break;
    }
    return app.exec();
}
