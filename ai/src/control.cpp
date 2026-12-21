#include "socketclient.h"

#include <QCoreApplication>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QProcess>
#include <QStandardPaths>
#include <QTextStream>
#include <QThread>
#include <QVector>
#include <QStringList>

#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

using namespace flux::ai;

static QString inputdPath()
{
    QString p = QStandardPaths::findExecutable(QStringLiteral("flux-ai-inputd"));
    if (p.isEmpty()) p = QStringLiteral("/usr/bin/flux-ai-inputd");
    return p;
}

static bool ensureInputd()
{
    QLocalSocket probe;
    probe.connectToServer(adminSocketPath());
    if (probe.waitForConnected(200)) return true;
    const QString bin = inputdPath();
    if (!QFileInfo::exists(bin)) return false;
    if (!QProcess::startDetached(bin, {})) return false;
    for (int i = 0; i < 30; ++i) {
        QThread::msleep(100);
        QLocalSocket again;
        again.connectToServer(adminSocketPath());
        if (again.waitForConnected(150)) return true;
    }
    return false;
}

static QString askText(bool admin, const QString &prompt, bool *ok = nullptr)
{
#ifdef Q_OS_UNIX
    const bool tty = isatty(STDIN_FILENO);
#else
    const bool tty = true;
#endif
    QTextStream out(stdout);
    QTextStream in(stdin);
    out << prompt;
    out.flush();
    if (!tty) { if (ok) *ok = false; return QString(); }
    const QString line = in.readLine().trimmed();
    if (ok) *ok = true;
    return line;
}

static int sendAdmin(const QJsonObject &req, int timeoutMs = 15000)
{
    QString err = QStringLiteral("flux-ai-control: AI control broker is not running");
    if (!ensureInputd()) { QTextStream(stderr) << err << "\n"; return 1; }
    QByteArray raw;
    if (!sendLine(adminSocketPath(), req, timeoutMs, &raw)) {
        QTextStream(stderr) << "flux-ai-control: the control broker did not answer\n";
        return 1;
    }
    const QJsonObject o = parseObject(raw.trimmed());
    if (o.value(QStringLiteral("ok")).toBool()) {
        const QString text = o.value(QStringLiteral("text")).toString();
        if (!text.isEmpty()) QTextStream(stdout) << text << "\n";
        return 0;
    }
    QTextStream(stderr) << "flux-ai-control: " << o.value(QStringLiteral("error")).toString() << "\n";
    return 1;
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-ai-control"));

    QStringList args = QCoreApplication::arguments();
    if (args.size() < 2) {
        QTextStream(stderr) << "usage: flux-ai-control on|off|status|approve <kind> | move dx dy | click [left|right|middle] | type TEXT | key COMBO | scroll N | drag x1 y1 x2 y2 | screenshot\n";
        return 2;
    }
    args.removeFirst();
    const QString cmd = args.takeFirst();

    if (cmd == QStringLiteral("on")) {
        QString confirm;
        for (int i = 0; i < args.size(); ++i) if (args.at(i) == QStringLiteral("--confirm") && i + 1 < args.size()) confirm = args.at(++i);
        if (confirm.isEmpty()) {
            bool ok = false;
            confirm = askText(false, QStringLiteral("AI control lets the AI move the mouse and type.\nIt stays on until you stop it. Kill switch: SUPER+SHIFT+X.\nType ENABLE to turn it on: "), &ok);
            if (!ok) { QTextStream(stderr) << "flux-ai-control: confirmation needs a terminal, or pass --confirm ENABLE from the panel dialog.\n"; return 1; }
        }
        if (confirm != QStringLiteral("ENABLE")) { QTextStream(stderr) << "flux-ai-control: not enabled (confirmation did not match).\n"; return 1; }
        return sendAdmin(QJsonObject{{QStringLiteral("cmd"), QStringLiteral("enable")}, {QStringLiteral("confirm"), confirm}});
    }
    if (cmd == QStringLiteral("off")) {
        QByteArray raw;
        if (!sendLine(adminSocketPath(), QJsonObject{{QStringLiteral("cmd"), QStringLiteral("disable")}}, 5000, &raw)) {
            QTextStream(stdout) << "AI control: off\n";
            return 0;
        }
        const QJsonObject o = parseObject(raw.trimmed());
        QTextStream(stdout) << (o.value(QStringLiteral("ok")).toBool() ? QStringLiteral("AI control is off\n") : o.value(QStringLiteral("error")).toString() + QLatin1Char('\n'));
        return 0;
    }
    if (cmd == QStringLiteral("status")) {
        QByteArray raw;
        if (!sendLine(adminSocketPath(), QJsonObject{{QStringLiteral("cmd"), QStringLiteral("status")}}, 3000, &raw)) {
            QTextStream(stdout) << "AI control: off (broker not running)\n";
            return 0;
        }
        const QJsonObject o = parseObject(raw.trimmed());
        QTextStream(stdout) << (o.value(QStringLiteral("enabled")).toBool() ? QStringLiteral("AI control: ON\n") : QStringLiteral("AI control: off\n"));
        return 0;
    }
    if (cmd == QStringLiteral("approve")) {
        if (args.isEmpty()) { QTextStream(stderr) << "flux-ai-control: approve needs a kind: password, payment, delete, send or all\n"; return 2; }
        const QString kind = args.first();
        QString confirm;
        for (int i = 1; i < args.size(); ++i) if (args.at(i) == QStringLiteral("--confirm") && i + 1 < args.size()) confirm = args.at(++i);
        if (confirm.isEmpty()) {
            bool ok = false;
            confirm = askText(false, QStringLiteral("The AI asks for your yes for: %1.\nType YES to allow one action in the next 60 seconds: ").arg(kind), &ok);
            if (!ok) { QTextStream(stderr) << "flux-ai-control: approval needs a terminal or --confirm YES.\n"; return 1; }
        }
        if (confirm != QStringLiteral("YES")) { QTextStream(stderr) << "flux-ai-control: not approved.\n"; return 1; }
        return sendAdmin(QJsonObject{{QStringLiteral("cmd"), QStringLiteral("approve")}, {QStringLiteral("kind"), kind}, {QStringLiteral("confirm"), confirm}});
    }

    QJsonObject req{{QStringLiteral("cmd"), cmd}};
    if (cmd == QStringLiteral("move")) {
        if (args.size() < 2) { QTextStream(stderr) << "flux-ai-control: move dx dy\n"; return 2; }
        req.insert(QStringLiteral("dx"), args.at(0).toInt());
        req.insert(QStringLiteral("dy"), args.at(1).toInt());
    } else if (cmd == QStringLiteral("click")) {
        req.insert(QStringLiteral("button"), args.value(0, QStringLiteral("left")));
    } else if (cmd == QStringLiteral("scroll")) {
        req.insert(QStringLiteral("amount"), args.value(0, QStringLiteral("1")).toInt());
    } else if (cmd == QStringLiteral("type")) {
        if (args.isEmpty()) { QTextStream(stderr) << "flux-ai-control: type TEXT\n"; return 2; }
        req.insert(QStringLiteral("text"), args.join(QLatin1Char(' ')));
    } else if (cmd == QStringLiteral("key")) {
        if (args.isEmpty()) { QTextStream(stderr) << "flux-ai-control: key COMBO\n"; return 2; }
        req.insert(QStringLiteral("combo"), args.join(QLatin1Char(' ')));
    } else if (cmd == QStringLiteral("drag")) {
        if (args.size() < 4) { QTextStream(stderr) << "flux-ai-control: drag x1 y1 x2 y2 (relative move x2-x1, y2-y1)\n"; return 2; }
        req.insert(QStringLiteral("x1"), args.at(0).toInt());
        req.insert(QStringLiteral("y1"), args.at(1).toInt());
        req.insert(QStringLiteral("x2"), args.at(2).toInt());
        req.insert(QStringLiteral("y2"), args.at(3).toInt());
    } else if (cmd == QStringLiteral("screenshot")) {
    } else {
        QTextStream(stderr) << "flux-ai-control: unknown command '" << cmd << "'\n";
        return 2;
    }

    QByteArray raw;
    if (!sendLine(actionSocketPath(), req, 12000, &raw)) {
        QTextStream(stderr) << "flux-ai-control: AI control is off. Matt must turn it on: flux-ai-control on\n";
        return 1;
    }
    const QJsonObject o = parseObject(raw.trimmed());
    if (o.value(QStringLiteral("ok")).toBool()) {
        QTextStream(stdout) << o.value(QStringLiteral("text")).toString() << "\n";
        if (o.contains(QStringLiteral("path"))) QTextStream(stdout) << o.value(QStringLiteral("path")).toString() << "\n";
        return 0;
    }
    QTextStream(stderr) << "flux-ai-control: " << o.value(QStringLiteral("error")).toString() << "\n";
    return 1;
}
