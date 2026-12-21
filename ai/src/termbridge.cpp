// flux-ai-term-bridge — PTY bridge for foot.
// It relays the shell exactly as foot expects, and keeps the last 64 KiB of
// terminal OUTPUT in a private runtime file. It never records typed input.

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QSocketNotifier>
#include <QTimer>
#include <QByteArray>
#include <QChar>
#include <QFileDevice>
#include <QIODevice>
#include <QObject>
#include <QString>

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <pty.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

static int g_master = -1;
static volatile sig_atomic_t g_winch = 0;

static void onWinch(int) { g_winch = 1; }

static QString stripAnsiForLog(const QByteArray &raw)
{
    QString out;
    const QString s = QString::fromUtf8(raw);
    out.reserve(s.size());
    for (int i = 0; i < s.size(); ++i) {
        const QChar c = s.at(i);
        if (c == QLatin1Char('\x1b')) {
            if (i + 1 < s.size() && s.at(i + 1) == QLatin1Char('[')) {
                i += 2;
                while (i < s.size() && !(s.at(i).unicode() >= 0x40 && s.at(i).unicode() <= 0x7e)) ++i;
            } else if (i + 1 < s.size()) {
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
    QCoreApplication::setApplicationName(QStringLiteral("flux-ai-term-bridge"));

    QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runtime.isEmpty()) runtime = QDir::tempPath();
    const QString dir = QDir(runtime).filePath(QStringLiteral("flux/ai/terminal"));
    QDir().mkpath(dir);

    struct winsize ws {};
    ws.ws_row = 40;
    ws.ws_col = 120;
    if (isatty(STDIN_FILENO)) ioctl(STDIN_FILENO, TIOCGWINSZ, &ws);

    int master = -1;
    const pid_t pid = forkpty(&master, nullptr, nullptr, &ws);
    if (pid < 0) {
        std::fprintf(stderr, "flux-ai-term-bridge: forkpty failed: %s\n", std::strerror(errno));
        return 1;
    }
    if (pid == 0) {
        const char *shell = std::getenv("SHELL");
        if (!shell || !*shell) shell = "/bin/bash";
        setenv("FLUX_TERM_BRIDGE", "1", 1);
        char *const args[] = {const_cast<char *>(shell), const_cast<char *>("-l"), nullptr};
        execvp(shell, args);
        _exit(127);
    }
    g_master = master;
    ::fcntl(master, F_SETFL, ::fcntl(master, F_GETFL, 0) | O_NONBLOCK);

    const QString logPath = QDir(dir).filePath(QString::number(pid) + QStringLiteral(".log"));
    QFile logFile(logPath);
    logFile.open(QIODevice::WriteOnly | QIODevice::Truncate);
    logFile.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    QByteArray tail;
    constexpr int kTail = 65536;
    auto appendLog = [&](const QByteArray &raw) {
        const QByteArray clean = stripAnsiForLog(raw).toUtf8();
        tail.append(clean);
        if (tail.size() > kTail * 2) tail = tail.right(kTail);
        if (logFile.isOpen()) {
            logFile.write(clean);
            logFile.flush();
            if (logFile.size() > 262144) {
                logFile.resize(0);
                logFile.write(tail.right(kTail));
                logFile.flush();
            }
        }
    };

    std::signal(SIGWINCH, onWinch);
    QSocketNotifier inNotifier(STDIN_FILENO, QSocketNotifier::Read);
    QSocketNotifier outNotifier(master, QSocketNotifier::Read);
    QObject::connect(&inNotifier, &QSocketNotifier::activated, [&] {
        char buf[4096];
        const ssize_t n = ::read(STDIN_FILENO, buf, sizeof(buf));
        if (n > 0) {
            ssize_t off = 0;
            while (off < n) {
                const ssize_t w = ::write(master, buf + off, static_cast<size_t>(n - off));
                if (w <= 0) break;
                off += w;
            }
        } else if (n == 0) {
            QCoreApplication::quit();
        }
    });
    QObject::connect(&outNotifier, &QSocketNotifier::activated, [&] {
        char buf[8192];
        for (;;) {
            const ssize_t n = ::read(master, buf, sizeof(buf));
            if (n > 0) {
                appendLog(QByteArray(buf, static_cast<int>(n)));
                ssize_t off = 0;
                while (off < n) {
                    const ssize_t w = ::write(STDOUT_FILENO, buf + off, static_cast<size_t>(n - off));
                    if (w <= 0) break;
                    off += w;
                }
            } else if (n == 0) {
                QCoreApplication::quit();
                return;
            } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
                return;
            } else if (errno == EINTR) {
                continue;
            } else {
                QCoreApplication::quit();
                return;
            }
        }
    });
    QTimer winchTimer;
    winchTimer.setInterval(120);
    QObject::connect(&winchTimer, &QTimer::timeout, [&] {
        if (!g_winch) return;
        g_winch = 0;
        struct winsize nw {};
        if (ioctl(STDIN_FILENO, TIOCGWINSZ, &nw) == 0) ioctl(master, TIOCSWINSZ, &nw);
    });
    winchTimer.start();

    QObject::connect(&app, &QCoreApplication::aboutToQuit, [&] {
        if (pid > 0) kill(pid, SIGHUP);
        logFile.close();
    });
    QTimer childTimer;
    childTimer.setInterval(300);
    QObject::connect(&childTimer, &QTimer::timeout, [&] {
        int st = 0;
        const pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid) {
            QCoreApplication::quit();
        }
    });
    childTimer.start();

    const int rc = app.exec();
    QFile::remove(logPath);
    return rc;
}
