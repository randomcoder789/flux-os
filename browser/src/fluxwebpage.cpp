#include "fluxwebpage.h"

#include <QUrl>
#include <QWebEngineProfile>
#include <QObject>
#include <QString>

FluxWebPage::FluxWebPage(QWebEngineProfile *profile, QObject *parent)
    : QWebEnginePage(profile, parent) {}

bool FluxWebPage::isLoopbackHost(const QString &host)
{
    const QString h = host.trimmed().toLower();
    return h == QLatin1String("localhost") || h == QLatin1String("127.0.0.1")
        || h == QLatin1String("::1") || h == QLatin1String("[::1]")
        || h.endsWith(QLatin1String(".localhost"));
}

bool FluxWebPage::acceptNavigationRequest(const QUrl &url, NavigationType type, bool isMainFrame)
{
    if (isMainFrame && url.scheme() == QLatin1String("http") && !isLoopbackHost(url.host())) {
        QUrl upgraded = url;
        upgraded.setScheme(QStringLiteral("https"));
        upgraded.setPort(url.port() == 80 ? -1 : url.port());
        // Navigate to the secure URL and refuse the plain-text request.
        setUrl(upgraded);
        return false;
    }
    return QWebEnginePage::acceptNavigationRequest(url, type, isMainFrame);
}
