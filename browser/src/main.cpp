#include "adblock.h"
#include "browserwindow.h"

#include <QApplication>
#include <QFileInfo>
#include <QSettings>
#include <QUrl>
#include <QWebEngineProfile>

int main(int argc, char *argv[])
{
    // Flux browser hardening: block third-party cookies. The Chromium
    // renderer sandbox stays ON.
    QByteArray chromiumFlags = qgetenv("QTWEBENGINE_CHROMIUM_FLAGS");
    if (!chromiumFlags.contains("--test-third-party-cookie-phaseout")) {
        chromiumFlags += " --test-third-party-cookie-phaseout";
    }
    qputenv("QTWEBENGINE_CHROMIUM_FLAGS", chromiumFlags);

    QCoreApplication::setAttribute(Qt::AA_ShareOpenGLContexts);
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-browser"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));

    app.setStyleSheet(QStringLiteral(
        "QToolButton { min-height: 44px; padding: 8px 12px; font-size: 14px; border-radius: 8px; }"
        "QLineEdit { min-height: 42px; padding: 4px 10px; font-size: 16px; border-radius: 8px; }"
        "QTabBar::tab { height: 40px; padding: 0 16px; font-size: 14px; }"
        "QMenu::item { padding: 10px 24px; font-size: 14px; }"
        "QStatusBar { font-size: 12px; }"
    ));

    AdBlock adblock;
    adblock.load();

    BrowserWindow window(&adblock, QWebEngineProfile::defaultProfile(), false);
    window.show();

    const QStringList args = QCoreApplication::arguments();
    for (int i = 1; i < args.size(); ++i) {
        const QString arg = args.at(i);
        if (arg.startsWith(QLatin1Char('-'))) continue;
        QUrl url = QUrl::fromUserInput(arg);
        if (url.isValid()) window.openUrl(url);
        break;
    }
    return app.exec();
}
