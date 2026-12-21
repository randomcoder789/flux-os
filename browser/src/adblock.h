#pragma once

#include <QHash>
#include <QMutex>
#include <QObject>
#include <QRegularExpression>
#include <QSet>
#include <QStringList>
#include <QUrl>
#include <QVector>
#include <QWebEngineUrlRequestInterceptor>
#include <QPair>
#include <QString>
#include <QWebEngineUrlRequestInfo>

struct AdRule {
    QRegularExpression regex;
    QSet<QString> includeDomains;
    QSet<QString> excludeDomains;
    bool thirdPartyOnly = false;
    bool firstPartyOnly = false;
};

// AdBlock is a small, deliberately limited Adblock Plus style engine.
// It reads EasyList and EasyPrivacy and supports:
//   - host rules (||example.com^)
//   - path/pattern rules without unsupported options
//   - @@ exception rules
//   - third-party and first-party options
//   - domain= option
//   - element hiding rules (## and domain##) injected as CSS
// Advanced options and procedural cosmetic filters are skipped on purpose.
class AdBlock : public QWebEngineUrlRequestInterceptor {
    Q_OBJECT
public:
    explicit AdBlock(QObject *parent = nullptr);

    void load();
    bool isSiteEnabled(const QString &host) const;
    void setSiteEnabled(const QString &host, bool enabled);

    QString cosmeticCss(const QUrl &url) const;
    int ruleCount() const { return m_hostCount + m_rules.size(); }
    QStringList loadedFiles() const { return m_loadedFiles; }

    void interceptRequest(QWebEngineUrlRequestInfo &info) override;

signals:
    void requestBlocked(const QUrl &url, const QString &firstPartyHost);

private:
    static bool domainMatches(const QSet<QString> &domains, const QString &host);
    static bool exceptionMatches(const QString &url, const QString &host,
                                 const QVector<AdRule> &rules);
    static void addPatternRule(QVector<AdRule> &rules, const QString &pattern,
                               const QString &options, int maxRules);
    static QString cssSelectorFor(const QString &domainList, const QString &selector, const QString &host);

    mutable QMutex m_mutex;
    QSet<QString> m_hosts;
    QVector<AdRule> m_rules;
    QVector<AdRule> m_exceptions;
    QVector<QPair<QString, QString>> m_cosmetic; // domain (empty = generic), selector
    QSet<QString> m_disabledSites;
    QStringList m_loadedFiles;
    int m_hostCount = 0;
    static constexpr int MaxPatternRules = 12000;
    static constexpr int MaxCosmeticRules = 6000;
    static constexpr int MaxCssBytes = 350000;
};
