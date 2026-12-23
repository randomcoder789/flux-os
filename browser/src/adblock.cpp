#include "adblock.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSettings>
#include <QStandardPaths>
#include <QStringConverter>
#include <QStringList>
#include <QTextStream>
#include <QWebEngineUrlRequestInfo>
#include <QChar>
#include <QIODevice>
#include <QMutexLocker>
#include <QPair>
#include <QString>

namespace {
QString cleanHost(QString host)
{
    host = host.trimmed().toLower();
    while (host.endsWith('.')) host.chop(1);
    return host;
}

QString escapeRegex(const QString &in)
{
    QString out;
    out.reserve(in.size() * 2);
    for (const QChar ch : in) {
        if (QStringLiteral("\\^$.|?+()[]{}").contains(ch)) out += QLatin1Char('\\');
        out += ch;
    }
    return out;
}

// Convert a basic Adblock Plus pattern to a regular expression.
QString abpToRegex(QString pattern)
{
    bool anchorStart = false;
    bool anchorEnd = false;
    QString prefix;
    if (pattern.startsWith("||")) {
        anchorStart = true; pattern.remove(0, 2);
        prefix = QStringLiteral("^https?://(?:[^/]+\\.)?");
    } else if (pattern.startsWith("|")) {
        anchorStart = true; pattern.remove(0, 1);
    }
    if (pattern.endsWith("|")) { anchorEnd = true; pattern.chop(1); }

    QString re = prefix;
    for (int i = 0; i < pattern.size(); ++i) {
        const QChar ch = pattern.at(i);
        if (ch == '*') re += QStringLiteral(".*");
        else if (ch == '^') re += QStringLiteral("(?:[^A-Za-z0-9_.%\\-]|$)");
        else re += escapeRegex(QString(ch));
    }
    if (anchorEnd) re += QStringLiteral("$");
    if (!anchorStart && pattern.contains('.')) re.prepend(QStringLiteral(".*"));
    return QStringLiteral("(?i)") + re;
}

bool isPlainHostRule(const QString &pattern, QString *host)
{
    if (!pattern.startsWith("||")) return false;
    QString body = pattern.mid(2);
    int cut = body.indexOf('^');
    if (cut < 0) cut = body.size();
    body = body.left(cut);
    if (body.isEmpty() || body.contains('/') || body.contains('*') || body.contains('|')) return false;
    for (const QChar c : body) {
        if (!(c.isLetterOrNumber() || c == '.' || c == '-' || c == '_' || c == '%')) return false;
    }
    *host = cleanHost(body);
    return !host->isEmpty() && host->contains('.');
}

bool domainInRule(const QSet<QString> &domains, const QString &host)
{
    if (domains.isEmpty()) return false;
    for (const QString &d : domains) {
        if (host == d || host.endsWith(QLatin1Char('.') + d)) return true;
    }
    return false;
}

QString browserConfigPath()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation))
        .filePath(QStringLiteral("flux/flux-browser.conf"));
}
} // namespace

AdBlock::AdBlock(QObject *parent)
    : QWebEngineUrlRequestInterceptor(parent)
{
    QSettings settings(browserConfigPath(), QSettings::IniFormat);
    const QStringList disabled = settings.value(QStringLiteral("adblock/disabledSites")).toStringList();
    for (const QString &s : disabled) m_disabledSites.insert(cleanHost(s));
}

bool AdBlock::isSiteEnabled(const QString &host) const
{
    const QString h = cleanHost(host);
    if (h.isEmpty()) return true;
    QMutexLocker lock(&m_mutex);
    for (const QString &d : m_disabledSites) {
        if (h == d || h.endsWith(QLatin1Char('.') + d)) return false;
    }
    return true;
}

void AdBlock::setSiteEnabled(const QString &host, bool enabled)
{
    const QString h = cleanHost(host);
    if (h.isEmpty()) return;
    QMutexLocker lock(&m_mutex);
    if (enabled) m_disabledSites.remove(h);
    else m_disabledSites.insert(h);
    QStringList disabledList;
    for (const QString &site : m_disabledSites) disabledList << site;
    const QString configPath = browserConfigPath();
    QDir().mkpath(QFileInfo(configPath).absolutePath());
    QSettings settings(configPath, QSettings::IniFormat);
    settings.setValue(QStringLiteral("adblock/disabledSites"), disabledList);
}

void AdBlock::load()
{
    QStringList dirs;
    dirs << QStringLiteral("/var/lib/flux/browser/filters")
         << QStringLiteral("/usr/share/flux/browser/filters");
    QStringList files;
    for (const QString &name : { QStringLiteral("easylist.txt"), QStringLiteral("easylistprivacy.txt") }) {
        for (const QString &dir : dirs) {
            const QString path = QDir(dir).filePath(name);
            const QFileInfo fi(path);
            if (fi.exists() && fi.size() > 1024) { files << path; break; }
        }
    }

    QSet<QString> hosts;
    QVector<AdRule> rules;
    QVector<AdRule> exceptions;
    QVector<QPair<QString, QString>> cosmetic;
    for (const QString &path : files) {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) continue;
        const QString text = QString::fromUtf8(file.readAll());
        const QStringList lines = text.split(QLatin1Char('\n'));
        for (QString line : lines) {
            line = line.trimmed();
            if (line.isEmpty() || line.startsWith(QLatin1Char('!')) || line.startsWith(QLatin1Char('['))) continue;
            if (line.contains(QStringLiteral("#@#"))) continue; // cosmetic exceptions are not supported
            if (line.contains(QStringLiteral("#?#")) || line.contains(QStringLiteral("#$#"))) continue;

            const int cosmeticPos = line.indexOf(QStringLiteral("##"));
            if (cosmeticPos >= 0) {
                if (cosmetic.size() >= MaxCosmeticRules) continue;
                const QString domainPart = line.left(cosmeticPos).trimmed().toLower();
                const QString selector = line.mid(cosmeticPos + 2).trimmed();
                if (selector.isEmpty() || selector.contains(QLatin1Char('{')) || selector.contains(QStringLiteral(":has(")) || selector.contains(QStringLiteral(":upward("))) continue;
                if (domainPart.isEmpty()) {
                    cosmetic.append({ QString(), selector });
                } else if (!domainPart.contains(QLatin1Char('~')) && !domainPart.contains(QLatin1Char('/'))) {
                    for (const QString &d : domainPart.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
                        const QString host = cleanHost(d);
                        if (!host.isEmpty()) cosmetic.append({ host, selector });
                    }
                }
                continue;
            }

            bool isException = false;
            QString body = line;
            if (body.startsWith(QStringLiteral("@@"))) { isException = true; body.remove(0, 2); }
            QString options;
            const int dollar = body.indexOf(QLatin1Char('$'));
            if (dollar >= 0) { options = body.mid(dollar + 1); body = body.left(dollar); }
            if (body.isEmpty()) continue;

            // Skip option types that change semantics in ways this small engine
            // does not implement. This is conservative: it may miss ads, not
            // overblock normal page content.
            if (!options.isEmpty()) {
                bool supported = true;
                for (const QString &opt : options.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
                    const QString o = opt.trimmed().toLower();
                    if (o == QStringLiteral("third-party") || o == QStringLiteral("~third-party")
                        || o == QStringLiteral("first-party") || o.startsWith(QStringLiteral("domain="))) continue;
                    supported = false; break;
                }
                if (!supported) continue;
            }

            QString host;
            if (!isException && options.isEmpty() && isPlainHostRule(body, &host)) {
                hosts.insert(host);
                continue;
            }
            if (isException) addPatternRule(exceptions, body, options, MaxPatternRules);
            else if (rules.size() < MaxPatternRules) addPatternRule(rules, body, options, MaxPatternRules);
        }
    }

    QMutexLocker lock(&m_mutex);
    m_hosts = hosts;
    m_hostCount = hosts.size();
    m_rules = rules;
    m_exceptions = exceptions;
    m_cosmetic = cosmetic;
    m_loadedFiles = files;
}

void AdBlock::addPatternRule(QVector<AdRule> &rules, const QString &pattern, const QString &options, int maxRules)
{
    if (rules.size() >= maxRules) return;
    if (pattern.isEmpty() || pattern.size() > 400) return;
    AdRule rule;
    rule.regex.setPattern(abpToRegex(pattern));
    rule.regex.setPatternOptions(QRegularExpression::CaseInsensitiveOption);
    if (!rule.regex.isValid()) return;
    if (!options.isEmpty()) {
        for (const QString &opt : options.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
            const QString o = opt.trimmed().toLower();
            if (o == QStringLiteral("third-party")) rule.thirdPartyOnly = true;
            else if (o == QStringLiteral("~third-party")) rule.firstPartyOnly = true;
            else if (o.startsWith(QStringLiteral("domain="))) {
                for (const QString &d : o.mid(7).split(QLatin1Char('|'), Qt::SkipEmptyParts)) {
                    const QString dh = cleanHost(d);
                    if (dh.isEmpty()) continue;
                    if (dh.startsWith(QLatin1Char('~'))) rule.excludeDomains.insert(dh.mid(1));
                    else rule.includeDomains.insert(dh);
                }
            }
        }
    }
    rules.append(rule);
}

bool AdBlock::domainMatches(const QSet<QString> &domains, const QString &host)
{
    return domainInRule(domains, host);
}

bool AdBlock::exceptionMatches(const QString &url, const QString &host, const QVector<AdRule> &rules)
{
    for (const AdRule &r : rules) {
        if (r.thirdPartyOnly && host != QUrl(url).host()) continue;
        if (r.firstPartyOnly && host == QUrl(url).host()) continue;
        if (!r.includeDomains.isEmpty() && !domainMatches(r.includeDomains, host)) continue;
        if (domainMatches(r.excludeDomains, host)) continue;
        if (r.regex.match(url).hasMatch()) return true;
    }
    return false;
}

QString AdBlock::cosmeticCss(const QUrl &url) const
{
    const QString host = cleanHost(url.host());
    QStringList selectors;
    {
        QMutexLocker lock(&m_mutex);
        for (const auto &pair : m_cosmetic) {
            if (pair.first.isEmpty()) selectors << pair.second;
            else if (host == pair.first || host.endsWith(QLatin1Char('.') + pair.first)) selectors << pair.second;
        }
    }
    QString css;
    css.reserve(qMin(selectors.size() * 32, MaxCssBytes));
    for (const QString &sel : selectors) {
        if (sel.isEmpty() || sel.contains(QLatin1Char('{')) || sel.contains(QLatin1Char('}'))) continue;
        const QString rule = sel + QStringLiteral("{display:none!important}\n");
        if (css.size() + rule.size() > MaxCssBytes) break;
        css += rule;
    }
    return css;
}

void AdBlock::interceptRequest(QWebEngineUrlRequestInfo &info)
{
    const QUrl req = info.requestUrl();
    if (!req.isValid()) return;
    if (req.scheme() != QStringLiteral("http") && req.scheme() != QStringLiteral("https")) return;
    const QString url = req.toString(QUrl::FullyEncoded);
    const QString host = cleanHost(req.host());
    QString firstPartyHost = cleanHost(info.firstPartyUrl().host());
    if (firstPartyHost.isEmpty()) firstPartyHost = host;

    if (!isSiteEnabled(firstPartyHost)) return;

    bool blocked = false;
    {
        QMutexLocker lock(&m_mutex);
        QString candidate = host;
        while (!candidate.isEmpty()) {
            if (m_hosts.contains(candidate)) { blocked = true; break; }
            const int dot = candidate.indexOf(QLatin1Char('.'));
            if (dot < 0) break;
            candidate = candidate.mid(dot + 1);
        }
        if (!blocked) {
            const bool thirdParty = host != firstPartyHost;
            for (const AdRule &r : m_rules) {
                if (r.thirdPartyOnly && !thirdParty) continue;
                if (r.firstPartyOnly && thirdParty) continue;
                if (!r.includeDomains.isEmpty() && !domainMatches(r.includeDomains, firstPartyHost)) continue;
                if (domainMatches(r.excludeDomains, firstPartyHost)) continue;
                if (r.regex.match(url).hasMatch()) { blocked = true; break; }
            }
        }
        if (blocked && !m_exceptions.isEmpty() && exceptionMatches(url, firstPartyHost, m_exceptions)) blocked = false;
    }
    if (blocked) {
        info.block(true);
        emit requestBlocked(req, firstPartyHost);
    }
}
