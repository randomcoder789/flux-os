#include "socketclient.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QStandardPaths>
#include <QTextStream>
#include <QFileInfo>
#include <QChar>
#include <QFileDevice>
#include <QIODevice>
#include <QStringList>

using namespace flux::ai;

static QString stripAnsi(QString s)
{
    QString out;
    out.reserve(s.size());
    for (int i = 0; i < s.size(); ++i) {
        const QChar c = s.at(i);
        if (c == QLatin1Char('\x1b')) {
            if (i + 1 < s.size() && s.at(i + 1) == QLatin1Char('[')) {
                i += 2;
                while (i < s.size() && !(s.at(i).unicode() >= 0x40 && s.at(i).unicode() <= 0x7e)) ++i;
            } else {
                ++i;
            }
            continue;
        }
        if (c == QLatin1Char('\r')) continue;
        if (c.unicode() < 0x20 && c != QLatin1Char('\n') && c != QLatin1Char('\t')) continue;
        out.append(c);
    }
    return out;
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-ai-context"));

    QString screenshotPath;
    bool includeScreenshot = false;
    const QStringList args = QCoreApplication::arguments();
    for (int i = 1; i < args.size(); ++i) {
        if (args.at(i) == QStringLiteral("--screenshot") && i + 1 < args.size()) { screenshotPath = args.at(++i); includeScreenshot = true; }
        else if (args.at(i) == QStringLiteral("--screenshot")) { includeScreenshot = true; }
    }

    QJsonObject win;
    QProcess niri;
    niri.start(QStringLiteral("niri"), {QStringLiteral("msg"), QStringLiteral("--json"), QStringLiteral("focused-window")});
    if (niri.waitForFinished(1800) && niri.exitStatus() == QProcess::NormalExit && niri.exitCode() == 0) {
        const QByteArray raw = niri.readAllStandardOutput().trimmed();
        win = QJsonDocument::fromJson(raw).object();
    }

    QJsonObject out;
    const QString appId = win.value(QStringLiteral("app_id")).toString();
    const QString title = win.value(QStringLiteral("title")).toString();
    const qint64 pid = static_cast<qint64>(win.value(QStringLiteral("pid")).toDouble(0));
    out.insert(QStringLiteral("app_id"), appId);
    out.insert(QStringLiteral("title"), title);
    out.insert(QStringLiteral("pid"), pid);
    out.insert(QStringLiteral("sensitive"), false);
    out.insert(QStringLiteral("sensitive_kind"), QString());

    QString text;
    QString source = QStringLiteral("none");
    if (pid > 0) {
        QFile cf(QDir(contextDir()).filePath(QString::number(pid) + QStringLiteral(".json")));
        if (cf.open(QIODevice::ReadOnly)) {
            const QJsonObject ctx = QJsonDocument::fromJson(cf.readAll()).object();
            if (!ctx.value(QStringLiteral("private")).toBool(false)) {
                source = QStringLiteral("app-context");
                const QString app = ctx.value(QStringLiteral("app")).toString();
                out.insert(QStringLiteral("app"), app);
                out.insert(QStringLiteral("sensitive"), ctx.value(QStringLiteral("sensitive")).toBool(false));
                out.insert(QStringLiteral("sensitive_kind"), ctx.value(QStringLiteral("sensitive_kind")).toString());
                if (app == QStringLiteral("flux-browser")) {
                    text += QStringLiteral("Browser window: %1\nURL: %2\n\n").arg(title, ctx.value(QStringLiteral("url")).toString());
                    const QString kind = ctx.value(QStringLiteral("sensitive_kind")).toString();
                    if (ctx.value(QStringLiteral("sensitive")).toBool(false) && !kind.isEmpty()) {
                        text += QStringLiteral("[A %1 field has focus. Flux does not read or share its value. Matt types passwords; payment clicks need approval.]").arg(kind);
                    } else {
                        text += ctx.value(QStringLiteral("text")).toString();
                    }
                } else if (app == QStringLiteral("flux-office")) {
                    text += QStringLiteral("Open document: %1\nMode: %2\n\n").arg(ctx.value(QStringLiteral("path")).toString(), ctx.value(QStringLiteral("mode")).toString());
                    if (ctx.value(QStringLiteral("read_only")).toBool(false)) text += QStringLiteral("[Read-only file with warnings]\n");
                    text += ctx.value(QStringLiteral("selection")).toString();
                    if (ctx.contains(QStringLiteral("text"))) text += QStringLiteral("\n") + ctx.value(QStringLiteral("text")).toString();
                } else if (app == QStringLiteral("flux-red")) {
                    text += QStringLiteral("Flux Red run: %1\nCommand: %2\nFake network: %3\n\nOutput (tail):\n%4")
                                .arg(ctx.value(QStringLiteral("running")).toBool() ? QStringLiteral("active") : QStringLiteral("idle"),
                                     ctx.value(QStringLiteral("command")).toString(),
                                     ctx.value(QStringLiteral("fake_network")).toBool() ? QStringLiteral("on") : QStringLiteral("off"),
                                     ctx.value(QStringLiteral("output_tail")).toString());
                } else if (app == QStringLiteral("flux-files")) {
                    text += QStringLiteral("Folder: %1\nSelected: %2\n").arg(ctx.value(QStringLiteral("folder")).toString(), ctx.value(QStringLiteral("selection")).toString());
                    if (ctx.contains(QStringLiteral("text"))) text += QStringLiteral("\n") + ctx.value(QStringLiteral("text")).toString();
                    else if (ctx.contains(QStringLiteral("text_omitted"))) text += QStringLiteral("\n[%1]").arg(ctx.value(QStringLiteral("text_omitted")).toString());
                } else {
                    text += ctx.value(QStringLiteral("text")).toString();
                }
                if (text.size() > 32768) text = text.left(32768) + QStringLiteral("\n[cut]");
            }
        }
    }

    if (source == QStringLiteral("none") && (appId.contains(QStringLiteral("foot"), Qt::CaseInsensitive) || appId.contains(QStringLiteral("terminal"), Qt::CaseInsensitive)) && pid > 0) {
        QFile tf(QDir(runtimeDir()).filePath(QStringLiteral("terminal/%1.log").arg(pid)));
        if (tf.open(QIODevice::ReadOnly)) {
            source = QStringLiteral("terminal-buffer");
            text = stripAnsi(QString::fromUtf8(tf.read(65536)));
            if (text.size() > 32768) text = text.right(32768);
        }
    }

    if (source == QStringLiteral("none")) source = QStringLiteral("window-only");
    out.insert(QStringLiteral("source"), source);
    const QString uiContext = QStringLiteral(
        "[Flux UI context: Flux is Rime-inspired (github.com/AndreNijman/rime-os) with its own Flux identity: "
        "cozy, eccentric and futuristic, warm dark tones, soft glow, clean JetBrains Mono Nerd and DejaVu fonts. "
        "The look is user-customisable through ~/.config/flux/theme.toml and Flux Settings -> Appearance. "
        "If the user asks to restyle Flux, suggest concrete theme values or theme-file changes; do not claim you changed them.]\n");
    if (!text.isEmpty()) text = uiContext + QStringLiteral("\n") + text;
    else text = uiContext;
    out.insert(QStringLiteral("ui"), QStringLiteral("Rime-inspired, own Flux identity, user-customisable theme"));
    out.insert(QStringLiteral("text"), text);

    if (includeScreenshot) {
        if (screenshotPath.isEmpty()) screenshotPath = QDir(runtimeDir()).filePath(QStringLiteral("screen-preview.png"));
        QProcess grim;
        grim.start(QStringLiteral("grim"), {screenshotPath});
        const bool ok = grim.waitForFinished(4000) && grim.exitStatus() == QProcess::NormalExit && grim.exitCode() == 0 && QFileInfo::exists(screenshotPath);
        if (ok) QFile::setPermissions(screenshotPath, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        out.insert(QStringLiteral("screenshot"), ok ? screenshotPath : QString());
    }

    QTextStream(stdout) << QJsonDocument(out).toJson(QJsonDocument::Compact) << "\n";
    return 0;
}
