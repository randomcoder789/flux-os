#include "adblock.h"
#include "browserwindow.h"
#include "flux_theme.h"

#include <QApplication>
#include <QFileInfo>
#include <QSettings>
#include <QUrl>
#include <QWebEngineProfile>
#include <QByteArray>
#include <QCoreApplication>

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

    flux::theme::apply(app, QStringLiteral("browser"));

    AdBlock adblock;
    adblock.load();
    QWebEngineProfile *defaultProfile = QWebEngineProfile::defaultProfile();
    defaultProfile->setUrlRequestInterceptor(&adblock);

    BrowserWindow window(&adblock, defaultProfile, false);
    window.show();

    const QStringList args = QCoreApplication::arguments();
    // Every URL argument opens in its own tab (Flux: 5 tabs from one command).
    for (int i = 1; i < args.size(); ++i) {
        const QString arg = args.at(i);
        if (arg.startsWith(QLatin1Char('-'))) continue;
        QUrl url = QUrl::fromUserInput(arg);
        if (url.isValid()) window.openUrl(url);
    }
    return app.exec();
}
