#pragma once

#include <QWebEnginePage>
#include <QObject>
#include <QString>
#include <QUrl>
#include <QWebEngineProfile>

class QWebEngineProfile;

// Flux browser page:
// - HTTPS-only for public hosts. localhost/loopback stays available for lab work.
// - Every top-level http:// navigation is upgraded to https://, and the
//   original plain-text request is refused.
class FluxWebPage : public QWebEnginePage {
    Q_OBJECT
public:
    explicit FluxWebPage(QWebEngineProfile *profile, QObject *parent = nullptr);

protected:
    bool acceptNavigationRequest(const QUrl &url, NavigationType type, bool isMainFrame) override;

private:
    static bool isLoopbackHost(const QString &host);
};
