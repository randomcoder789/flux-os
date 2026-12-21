#include "socketclient.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QProcess>
#include <QStandardPaths>
#include <QTextStream>
#include <QTimer>

#include <csignal>

#ifdef Q_OS_LINUX
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#include <QVector>
#include <QChar>
#include <QFileDevice>
#include <QIODevice>
#include <QObject>
#include <QStringList>
#endif

using namespace flux::ai;

static volatile sig_atomic_t g_stop = 0;
static void onSignal(int) { g_stop = 1; }

struct Dev {
    int fd = -1;
    QString name;
};

static QJsonObject okObj(const QString &text = QString())
{
    QJsonObject o{{QStringLiteral("ok"), true}};
    if (!text.isEmpty()) o.insert(QStringLiteral("text"), text);
    return o;
}
static QJsonObject errObj(const QString &text)
{
    return QJsonObject{{QStringLiteral("ok"), false}, {QStringLiteral("error"), text}};
}

#ifdef Q_OS_LINUX
static bool createDevice(Dev &d, bool keyboard, const QString &name)
{
    d.fd = ::open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (d.fd < 0) return false;
    d.name = name;
    ioctl(d.fd, UI_SET_EVBIT, EV_KEY);
    ioctl(d.fd, UI_SET_EVBIT, EV_SYN);
    if (keyboard) {
        for (int k = 1; k <= KEY_MAX; ++k) ioctl(d.fd, UI_SET_KEYBIT, k);
    } else {
        ioctl(d.fd, UI_SET_EVBIT, EV_REL);
        ioctl(d.fd, UI_SET_RELBIT, REL_X);
        ioctl(d.fd, UI_SET_RELBIT, REL_Y);
        ioctl(d.fd, UI_SET_RELBIT, REL_WHEEL);
        ioctl(d.fd, UI_SET_RELBIT, REL_HWHEEL);
        ioctl(d.fd, UI_SET_KEYBIT, BTN_LEFT);
        ioctl(d.fd, UI_SET_KEYBIT, BTN_RIGHT);
        ioctl(d.fd, UI_SET_KEYBIT, BTN_MIDDLE);
    }
    struct uinput_setup us {};
    std::strncpy(us.name, name.toLocal8Bit().constData(), UINPUT_MAX_NAME_SIZE - 1);
    us.id.bustype = BUS_USB;
    us.id.vendor = 0x1f1f;
    us.id.product = keyboard ? 0x0002 : 0x0001;
    us.id.version = 1;
    if (ioctl(d.fd, UI_DEV_SETUP, &us) < 0) { ::close(d.fd); d.fd = -1; return false; }
    if (ioctl(d.fd, UI_DEV_CREATE) < 0) { ::close(d.fd); d.fd = -1; return false; }
    ::usleep(120000);
    return true;
}

static void destroyDevice(Dev &d)
{
    if (d.fd >= 0) {
        ioctl(d.fd, UI_DEV_DESTROY);
        ::close(d.fd);
        d.fd = -1;
    }
}

static void emitEvent(int fd, int type, int code, int value)
{
    if (fd < 0) return;
    struct input_event ev {};
    ev.type = static_cast<__u16>(type);
    ev.code = static_cast<__u16>(code);
    ev.value = value;
    (void)::write(fd, &ev, sizeof(ev));
}
static void syncDev(int fd) { emitEvent(fd, EV_SYN, SYN_REPORT, 0); }
#endif

struct KeyMap {
    int code = 0;
    bool shift = false;
    bool valid = false;
};

static KeyMap charKey(QChar c)
{
#ifdef Q_OS_LINUX
    const ushort u = c.unicode();
    if (u >= 'a' && u <= 'z') return {KEY_A + (u - 'a'), false, true};
    if (u >= 'A' && u <= 'Z') return {KEY_A + (u - 'A'), true, true};
    if (u >= '1' && u <= '9') return {KEY_1 + (u - '1'), false, true};
    switch (u) {
        case '0': return {KEY_0, false, true};
        case ' ': return {KEY_SPACE, false, true};
        case '\n': return {KEY_ENTER, false, true};
        case '\t': return {KEY_TAB, false, true};
        case '-': return {KEY_MINUS, false, true}; case '_': return {KEY_MINUS, true, true};
        case '=': return {KEY_EQUAL, false, true}; case '+': return {KEY_EQUAL, true, true};
        case '[': return {KEY_LEFTBRACE, false, true}; case '{': return {KEY_LEFTBRACE, true, true};
        case ']': return {KEY_RIGHTBRACE, false, true}; case '}': return {KEY_RIGHTBRACE, true, true};
        case '\\': return {KEY_BACKSLASH, false, true}; case '|': return {KEY_BACKSLASH, true, true};
        case ';': return {KEY_SEMICOLON, false, true}; case ':': return {KEY_SEMICOLON, true, true};
        case '\'': return {KEY_APOSTROPHE, false, true}; case '"': return {KEY_APOSTROPHE, true, true};
        case '`': return {KEY_GRAVE, false, true}; case '~': return {KEY_GRAVE, true, true};
        case ',': return {KEY_COMMA, false, true}; case '<': return {KEY_COMMA, true, true};
        case '.': return {KEY_DOT, false, true}; case '>': return {KEY_DOT, true, true};
        case '/': return {KEY_SLASH, false, true}; case '?': return {KEY_SLASH, true, true};
        case '!': return {KEY_1, true, true}; case '@': return {KEY_2, true, true};
        case '#': return {KEY_3, true, true}; case '$': return {KEY_4, true, true};
        case '%': return {KEY_5, true, true}; case '^': return {KEY_6, true, true};
        case '&': return {KEY_7, true, true}; case '*': return {KEY_8, true, true};
        case '(': return {KEY_9, true, true}; case ')': return {KEY_0, true, true};
        default: return {};
    }
#else
    Q_UNUSED(c);
    return {};
#endif
}

static int keyCode(const QString &token)
{
#ifdef Q_OS_LINUX
    const QString t = token.toLower();
    if (t.size() == 1) {
        const KeyMap m = charKey(t.at(0));
        return m.valid ? m.code : 0;
    }
    if (t == QStringLiteral("space")) return KEY_SPACE;
    if (t == QStringLiteral("enter") || t == QStringLiteral("return")) return KEY_ENTER;
    if (t == QStringLiteral("tab")) return KEY_TAB;
    if (t == QStringLiteral("esc") || t == QStringLiteral("escape")) return KEY_ESC;
    if (t == QStringLiteral("backspace")) return KEY_BACKSPACE;
    if (t == QStringLiteral("delete") || t == QStringLiteral("del")) return KEY_DELETE;
    if (t == QStringLiteral("up")) return KEY_UP;
    if (t == QStringLiteral("down")) return KEY_DOWN;
    if (t == QStringLiteral("left")) return KEY_LEFT;
    if (t == QStringLiteral("right")) return KEY_RIGHT;
    if (t == QStringLiteral("home")) return KEY_HOME;
    if (t == QStringLiteral("end")) return KEY_END;
    if (t == QStringLiteral("pageup")) return KEY_PAGEUP;
    if (t == QStringLiteral("pagedown")) return KEY_PAGEDOWN;
    if (t.startsWith(QLatin1Char('f'))) {
        bool ok = false;
        const int n = t.mid(1).toInt(&ok);
        if (ok && n >= 1 && n <= 12) return KEY_F1 + (n - 1);
    }
#endif
    return 0;
}

class InputBroker : public QObject {
    Q_OBJECT
public:
    explicit InputBroker(QObject *parent = nullptr) : QObject(parent)
    {
        m_lockTimer.setInterval(1000);
        connect(&m_lockTimer, &QTimer::timeout, this, &InputBroker::tick);
        m_lockTimer.start();
        m_logPath = QDir(dataDir()).filePath(QStringLiteral("control.log"));
        ensurePrivateDir(dataDir());
    }

    ~InputBroker() override { disable(true); }

    bool start()
    {
        ensurePrivateDir(runtimeDir());
        for (const QString &p : {adminSocketPath(), actionSocketPath()}) QLocalServer::removeServer(p);
        m_admin.setSocketOptions(QLocalServer::UserAccessOption);
        m_action.setSocketOptions(QLocalServer::UserAccessOption);
        if (!m_admin.listen(adminSocketPath()) || !m_action.listen(actionSocketPath())) return false;
        QFile::setPermissions(adminSocketPath(), QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        QFile::setPermissions(actionSocketPath(), QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        connect(&m_admin, &QLocalServer::newConnection, this, [this] { accept(m_admin, true); });
        connect(&m_action, &QLocalServer::newConnection, this, [this] { accept(m_action, false); });
        QFile pid(QDir(stateDir()).filePath(QStringLiteral("inputd.pid")));
        ensurePrivateDir(stateDir());
        if (pid.open(QIODevice::WriteOnly | QIODevice::Truncate)) { pid.write(QByteArray::number(QCoreApplication::applicationPid())); pid.close(); QFile::setPermissions(pid.fileName(), QFileDevice::ReadOwner | QFileDevice::WriteOwner); }
        writeState(QStringLiteral("off"));
        return true;
    }

private slots:
    void tick()
    {
        if (g_stop) { disable(true); QCoreApplication::quit(); return; }
        if (m_enabled && sessionLocked()) {
            audit(QStringLiteral("auto-off"), QStringLiteral("session locked"));
            disable(false);
        }
        if (m_enabled && m_approvalUntil.isValid() && QDateTime::currentDateTimeUtc() > m_approvalUntil) {
            m_approvalUntil = QDateTime();
            m_approvalKind.clear();
        }
    }

private:
    QLocalServer m_admin, m_action;
    QTimer m_lockTimer;
    bool m_enabled = false;
    QDateTime m_approvalUntil;
    QString m_approvalKind;
    QString m_activity = QStringLiteral("idle");
    QString m_logPath;
#ifdef Q_OS_LINUX
    Dev m_mice[2], m_keys[2];
#else
    Dev m_mice[2], m_keys[2];
#endif

    bool sessionLocked()
    {
        const QString sid = qEnvironmentVariable("XDG_SESSION_ID");
        if (sid.isEmpty()) return false;
        QProcess p;
        p.start(QStringLiteral("loginctl"), {QStringLiteral("show-session"), sid, QStringLiteral("-p"), QStringLiteral("LockedHint"), QStringLiteral("--value")});
        if (!p.waitForFinished(1500)) { p.kill(); return true; } // fail closed
        return QString::fromUtf8(p.readAllStandardOutput()).trimmed() == QStringLiteral("yes");
    }

    void audit(const QString &action, const QString &detail)
    {
        QFile f(m_logPath);
        if (!f.open(QIODevice::WriteOnly | QIODevice::Append)) return;
        f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        const QString line = QDateTime::currentDateTimeUtc().toString(Qt::ISODate) + QStringLiteral("  ") + action + QStringLiteral("  ") + detail + QStringLiteral("\n");
        f.write(line.toUtf8());
    }

    void writeState(const QString &state)
    {
        QFile f(QDir(runtimeDir()).filePath(QStringLiteral("control.state")));
        if (f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
            f.write((state + QStringLiteral(":") + m_activity).toUtf8());
        }
    }

    static QString commOf(qint64 pid)
    {
        QFile f(QStringLiteral("/proc/%1/comm").arg(pid));
        if (!f.open(QIODevice::ReadOnly)) return QString();
        return QString::fromUtf8(f.readAll()).trimmed();
    }
    static qint64 ppidOf(qint64 pid)
    {
        QFile f(QStringLiteral("/proc/%1/status").arg(pid));
        if (!f.open(QIODevice::ReadOnly)) return 0;
        while (!f.atEnd()) {
            const QString line = QString::fromUtf8(f.readLine());
            if (line.startsWith(QStringLiteral("PPid:"))) return line.section(QLatin1Char(':'), 1).trimmed().toLongLong();
        }
        return 0;
    }
    static bool isAiDescendant(qint64 pid)
    {
        qint64 cur = pid;
        for (int i = 0; i < 10 && cur > 1; ++i) {
            const QString c = commOf(cur);
            if (c == QStringLiteral("flux-ai-helper") || c == QStringLiteral("flux-ai-client") || c == QStringLiteral("flux-ai-inputd")) return true;
            cur = ppidOf(cur);
        }
        return false;
    }

    bool createDevices()
    {
#ifdef Q_OS_LINUX
        if (m_mice[0].fd >= 0) return true;
        const QString names[2] = {QStringLiteral("Flux AI Mouse 1"), QStringLiteral("Flux AI Mouse 2")};
        const QString knames[2] = {QStringLiteral("Flux AI Keyboard 1"), QStringLiteral("Flux AI Keyboard 2")};
        for (int i = 0; i < 2; ++i) {
            if (!createDevice(m_mice[i], false, names[i])) { disable(false); return false; }
            if (!createDevice(m_keys[i], true, knames[i])) { disable(false); return false; }
        }
        return true;
#else
        return false;
#endif
    }

    void disable(bool silent)
    {
        const bool was = m_enabled;
        m_enabled = false;
#ifdef Q_OS_LINUX
        for (Dev &d : m_mice) destroyDevice(d);
        for (Dev &d : m_keys) destroyDevice(d);
#endif
        m_approvalUntil = QDateTime();
        m_approvalKind.clear();
        m_activity = QStringLiteral("idle");
        writeState(QStringLiteral("off"));
        QFile::remove(QDir(runtimeDir()).filePath(QStringLiteral("control.on")));
        if (was && !silent) audit(QStringLiteral("disable"), QStringLiteral("control off"));
    }

    QString focusedContext()
    {
        QProcess p;
        p.start(QStringLiteral("flux-ai-context"), {});
        if (!p.waitForFinished(2500)) { p.kill(); return QString(); }
        return QString::fromUtf8(p.readAllStandardOutput());
    }

    static void reply(QLocalSocket *s, const QJsonObject &o)
    {
        s->write(QJsonDocument(o).toJson(QJsonDocument::Compact) + '\n');
        s->flush();
        s->disconnectFromServer();
    }

    void accept(QLocalServer &server, bool admin)
    {
        while (QLocalSocket *s = server.nextPendingConnection()) {
            connect(s, &QLocalSocket::readyRead, this, [this, s, admin] {
                if (!s->canReadLine()) return;
                const QJsonObject req = parseObject(s->readLine().trimmed());
                const QString cmd = req.value(QStringLiteral("cmd")).toString();
                const qint64 peer = peerPid(s);
                if (admin) handleAdmin(s, req, cmd, peer);
                else handleAction(s, req, cmd);
            });
            connect(s, &QLocalSocket::disconnected, s, &QObject::deleteLater);
        }
    }

    static qint64 peerPid(QLocalSocket *s)
    {
#ifdef Q_OS_LINUX
        struct ucred cred {};
        socklen_t len = sizeof(cred);
        if (getsockopt(s->socketDescriptor(), SOL_SOCKET, SO_PEERCRED, &cred, &len) == 0) return cred.pid;
#else
        Q_UNUSED(s);
#endif
        return 0;
    }

    void handleAdmin(QLocalSocket *s, const QJsonObject &req, const QString &cmd, qint64 peer)
    {
        if (isAiDescendant(peer)) { reply(s, errObj(QStringLiteral("The AI cannot turn control on or approve its own actions. Matt must do it."))); return; }
        if (cmd == QStringLiteral("status")) {
            QJsonObject o = okObj(m_enabled ? QStringLiteral("AI control: ON") : QStringLiteral("AI control: off"));
            o.insert(QStringLiteral("enabled"), m_enabled);
            o.insert(QStringLiteral("devices"), QJsonArray{QStringLiteral("Flux AI Mouse 1"), QStringLiteral("Flux AI Mouse 2"), QStringLiteral("Flux AI Keyboard 1"), QStringLiteral("Flux AI Keyboard 2")});
            reply(s, o);
            return;
        }
        if (cmd == QStringLiteral("enable")) {
            if (req.value(QStringLiteral("confirm")).toString() != QStringLiteral("ENABLE")) { reply(s, errObj(QStringLiteral("Confirmation missing. Type ENABLE."))); return; }
            if (sessionLocked()) { reply(s, errObj(QStringLiteral("The session is locked. Unlock first."))); return; }
            if (!m_enabled) {
                if (!createDevices()) { reply(s, errObj(QStringLiteral("Could not open /dev/uinput. Check the uinput module and udev rule."))); return; }
                m_enabled = true;
                QFile on(QDir(runtimeDir()).filePath(QStringLiteral("control.on")));
                if (on.open(QIODevice::WriteOnly | QIODevice::Truncate)) { on.write("on"); on.close(); QFile::setPermissions(on.fileName(), QFileDevice::ReadOwner | QFileDevice::WriteOwner); }
                audit(QStringLiteral("enable"), QStringLiteral("two mice and two keyboards"));
            }
            writeState(QStringLiteral("on"));
            reply(s, okObj(QStringLiteral("AI control is ON. Kill switch: SUPER+SHIFT+X")));
            return;
        }
        if (cmd == QStringLiteral("disable")) {
            disable(false);
            reply(s, okObj(QStringLiteral("AI control is off")));
            return;
        }
        if (cmd == QStringLiteral("approve")) {
            const QString kind = req.value(QStringLiteral("kind")).toString();
            if (req.value(QStringLiteral("confirm")).toString() != QStringLiteral("YES")) { reply(s, errObj(QStringLiteral("Confirmation missing. Type YES."))); return; }
            if (kind.isEmpty()) { reply(s, errObj(QStringLiteral("Missing action kind."))); return; }
            m_approvalKind = kind;
            m_approvalUntil = QDateTime::currentDateTimeUtc().addSecs(60);
            audit(QStringLiteral("approve"), kind + QStringLiteral(" for 60 seconds"));
            reply(s, okObj(QStringLiteral("Approved %1 for one action (60 seconds).").arg(kind)));
            return;
        }
        reply(s, errObj(QStringLiteral("unknown admin command")));
    }

    void handleAction(QLocalSocket *s, const QJsonObject &req, const QString &cmd)
    {
        if (!m_enabled) { reply(s, errObj(QStringLiteral("AI control is off. Matt must turn it on first."))); return; }
        if (sessionLocked()) { disable(false); reply(s, errObj(QStringLiteral("Session locked. AI control is now off."))); return; }

        QJsonObject ctx;
        if (cmd == QStringLiteral("type") || cmd == QStringLiteral("key") || cmd == QStringLiteral("click") || cmd == QStringLiteral("drag")) {
            ctx = parseObject(focusedContext().toUtf8());
            const bool sensitive = ctx.value(QStringLiteral("sensitive")).toBool(false);
            const QString kind = ctx.value(QStringLiteral("sensitive_kind")).toString();
            if (sensitive) {
                if (kind == QStringLiteral("password") && (cmd == QStringLiteral("type") || cmd == QStringLiteral("key"))) {
                    reply(s, errObj(QStringLiteral("This looks like a password field. Matt must type passwords himself.")));
                    return;
                }
                const bool approved = m_approvalUntil.isValid() && QDateTime::currentDateTimeUtc() <= m_approvalUntil
                    && (m_approvalKind == kind || m_approvalKind == QStringLiteral("all"));
                if (!approved) {
                    reply(s, errObj(QStringLiteral("This looks like a %1 action. Matt must approve it first: flux-ai-control approve %1 (or use the panel).").arg(kind.isEmpty() ? QStringLiteral("sensitive") : kind)));
                    return;
                }
                m_approvalUntil = QDateTime(); // one action only
                m_approvalKind.clear();
            }
        }

        bool ok = true;
        QString message;
        QString logDetail;
#ifdef Q_OS_LINUX
        if (cmd == QStringLiteral("move")) {
            const int dx = req.value(QStringLiteral("dx")).toInt();
            const int dy = req.value(QStringLiteral("dy")).toInt();
            emitEvent(m_mice[0].fd, EV_REL, REL_X, dx); emitEvent(m_mice[0].fd, EV_REL, REL_Y, dy); syncDev(m_mice[0].fd);
            logDetail = QStringLiteral("%1,%2").arg(dx).arg(dy);
        } else if (cmd == QStringLiteral("click")) {
            const QString b = req.value(QStringLiteral("button")).toString(QStringLiteral("left"));
            const int code = b == QStringLiteral("right") ? BTN_RIGHT : (b == QStringLiteral("middle") ? BTN_MIDDLE : BTN_LEFT);
            emitEvent(m_mice[0].fd, EV_KEY, code, 1); syncDev(m_mice[0].fd); ::usleep(30000);
            emitEvent(m_mice[0].fd, EV_KEY, code, 0); syncDev(m_mice[0].fd);
            logDetail = b;
        } else if (cmd == QStringLiteral("scroll")) {
            const int n = req.value(QStringLiteral("amount")).toInt(1);
            emitEvent(m_mice[0].fd, EV_REL, REL_WHEEL, n); syncDev(m_mice[0].fd);
            logDetail = QString::number(n);
        } else if (cmd == QStringLiteral("drag")) {
            const int dx = req.value(QStringLiteral("x2")).toInt() - req.value(QStringLiteral("x1")).toInt();
            const int dy = req.value(QStringLiteral("y2")).toInt() - req.value(QStringLiteral("y1")).toInt();
            emitEvent(m_mice[0].fd, EV_KEY, BTN_LEFT, 1); syncDev(m_mice[0].fd); ::usleep(30000);
            for (int i = 0; i < 8; ++i) { emitEvent(m_mice[0].fd, EV_REL, REL_X, dx / 8); emitEvent(m_mice[0].fd, EV_REL, REL_Y, dy / 8); syncDev(m_mice[0].fd); ::usleep(15000); }
            emitEvent(m_mice[0].fd, EV_KEY, BTN_LEFT, 0); syncDev(m_mice[0].fd);
            logDetail = QStringLiteral("%1,%2").arg(dx).arg(dy);
        } else if (cmd == QStringLiteral("type")) {
            const QString text = req.value(QStringLiteral("text")).toString();
            for (const QChar c : text) {
                const KeyMap km = charKey(c);
                if (!km.valid) { ok = false; message = QStringLiteral("Character not supported by the current US layout: U+%1").arg(QString::number(static_cast<uint>(c.unicode()), 16).rightJustified(4, QLatin1Char('0'))); break; }
                if (km.shift) { emitEvent(m_keys[0].fd, EV_KEY, KEY_LEFTSHIFT, 1); syncDev(m_keys[0].fd); }
                emitEvent(m_keys[0].fd, EV_KEY, km.code, 1); syncDev(m_keys[0].fd); ::usleep(8000);
                emitEvent(m_keys[0].fd, EV_KEY, km.code, 0); syncDev(m_keys[0].fd);
                if (km.shift) { emitEvent(m_keys[0].fd, EV_KEY, KEY_LEFTSHIFT, 0); syncDev(m_keys[0].fd); }
                ::usleep(8000);
            }
            logDetail = QStringLiteral("[text of %1 characters, not logged]").arg(text.size());
        } else if (cmd == QStringLiteral("key")) {
            const QStringList tokens = req.value(QStringLiteral("combo")).toString().toLower().split(QLatin1Char('+'), Qt::SkipEmptyParts);
            if (tokens.isEmpty()) { ok = false; message = QStringLiteral("Empty key combo."); }
            QVector<int> mods, keys;
            for (const QString &t : tokens) {
                if (t == QStringLiteral("ctrl") || t == QStringLiteral("control")) mods << KEY_LEFTCTRL;
                else if (t == QStringLiteral("alt")) mods << KEY_LEFTALT;
                else if (t == QStringLiteral("shift")) mods << KEY_LEFTSHIFT;
                else if (t == QStringLiteral("super") || t == QStringLiteral("meta") || t == QStringLiteral("win")) mods << KEY_LEFTMETA;
                else { const int k = keyCode(t); if (!k) { ok = false; message = QStringLiteral("Unknown key: %1").arg(t); break; } keys << k; }
            }
            if (ok && keys.isEmpty()) { ok = false; message = QStringLiteral("Key combo needs a key, not only modifiers."); }
            if (ok) {
                for (int m : mods) emitEvent(m_keys[0].fd, EV_KEY, m, 1);
                for (int k : keys) emitEvent(m_keys[0].fd, EV_KEY, k, 1);
                syncDev(m_keys[0].fd); ::usleep(20000);
                for (int i = keys.size() - 1; i >= 0; --i) emitEvent(m_keys[0].fd, EV_KEY, keys.at(i), 0);
                for (int i = mods.size() - 1; i >= 0; --i) emitEvent(m_keys[0].fd, EV_KEY, mods.at(i), 0);
                syncDev(m_keys[0].fd);
            }
            logDetail = req.value(QStringLiteral("combo")).toString();
        } else if (cmd == QStringLiteral("screenshot")) {
            const QString path = QDir(runtimeDir()).filePath(QStringLiteral("control-shot.png"));
            QProcess grim;
            grim.start(QStringLiteral("grim"), {path});
            if (grim.waitForFinished(5000) && grim.exitStatus() == QProcess::NormalExit && grim.exitCode() == 0 && QFile::exists(path)) {
                QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
                logDetail = QStringLiteral("screenshot saved privately");
                m_activity = QStringLiteral("screenshot");
                writeState(m_enabled ? QStringLiteral("on") : QStringLiteral("off"));
                audit(QStringLiteral("action"), QStringLiteral("screenshot"));
                QJsonObject o = okObj(QStringLiteral("Screenshot saved."));
                o.insert(QStringLiteral("path"), path);
                reply(s, o);
                return;
            }
            ok = false; message = QStringLiteral("grim could not take a screenshot.");
        } else {
            ok = false; message = QStringLiteral("unknown action. Use move, click, type, key, scroll, drag or screenshot.");
        }
#else
        ok = false; message = QStringLiteral("AI control needs Linux uinput.");
#endif
        if (ok) {
            m_activity = cmd;
            writeState(QStringLiteral("on"));
            audit(QStringLiteral("action"), cmd + (logDetail.isEmpty() ? QString() : QStringLiteral(" ") + logDetail));
            reply(s, okObj(QStringLiteral("%1 done").arg(cmd)));
        } else {
            audit(QStringLiteral("refused"), cmd + QStringLiteral(": ") + message);
            reply(s, errObj(message));
        }
    }
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-ai-inputd"));
    std::signal(SIGTERM, onSignal);
    std::signal(SIGINT, onSignal);
    std::signal(SIGHUP, onSignal);
    InputBroker broker;
    if (!broker.start()) {
        QTextStream(stderr) << "flux-ai-inputd: could not listen on the control socket\n";
        return 1;
    }
    return app.exec();
}

#include "inputd.moc"
