#include "runner.h"

#include <QDir>
#include <QFile>
#include <QProcess>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <QTimer>
#include <QVector>

#ifdef Q_OS_LINUX
#include <cerrno>
#include <csignal>
#include <cstring>
#include <fcntl.h>
#include <pty.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#endif

namespace flux::red {

PtyRunner::PtyRunner(QObject *parent) : QObject(parent) {}

PtyRunner::~PtyRunner()
{
    terminate();
}

void PtyRunner::closeMaster()
{
#ifdef Q_OS_LINUX
    if (m_notifier) { m_notifier->setEnabled(false); m_notifier->deleteLater(); m_notifier = nullptr; }
    if (m_master >= 0) { ::close(m_master); m_master = -1; }
#endif
}

void PtyRunner::finish(int exitCode, const QString &status)
{
    if (!m_running) return;
    m_running = false;
#ifdef Q_OS_LINUX
    if (m_pid > 0) {
        int st = 0;
        ::waitpid(static_cast<pid_t>(m_pid), &st, 0);
        m_pid = -1;
    }
    closeMaster();
#endif
    emit finished(exitCode, status);
}

bool PtyRunner::start(const QString &program, const QStringList &args, const QString &workdir)
{
    if (m_running) return false;
    m_display = program;
    for (const QString &a : args) m_display += QLatin1Char(' ') + (a.contains(QLatin1Char(' ')) ? QStringLiteral("\"%1\"").arg(a) : a);
    const QString resolved = QStandardPaths::findExecutable(program);
    const QByteArray exe = (resolved.isEmpty() ? program : resolved).toLocal8Bit();

#ifdef Q_OS_LINUX
    struct winsize ws {};
    ws.ws_row = 40;
    ws.ws_col = 120;
    int master = -1;
    const pid_t pid = ::forkpty(&master, nullptr, nullptr, &ws);
    if (pid < 0) {
        emit output(QStringLiteral("Could not start a PTY: %1\n").arg(QString::fromLocal8Bit(std::strerror(errno))));
        emit finished(127, QStringLiteral("failed"));
        return false;
    }
    if (pid == 0) {
        if (!workdir.isEmpty()) {
            QByteArray wd = QDir(workdir).absolutePath().toLocal8Bit();
            (void)::chdir(wd.constData());
        }
        QByteArray prog = exe;
        QVector<QByteArray> storage;
        storage.reserve(args.size() + 1);
        storage.append(prog);
        for (const QString &a : args) storage.append(a.toLocal8Bit());
        QVector<char *> argv;
        argv.reserve(storage.size() + 1);
        for (QByteArray &b : storage) argv.append(b.data());
        argv.append(nullptr);
        ::execvp(prog.constData(), argv.data());
        const QByteArray msg = QByteArray("flux-red: cannot run ") + prog + ": " + std::strerror(errno) + "\n";
        (void)::write(STDERR_FILENO, msg.constData(), static_cast<size_t>(msg.size()));
        _exit(127);
    }
    ::fcntl(master, F_SETFL, ::fcntl(master, F_GETFL, 0) | O_NONBLOCK);
    m_master = master;
    m_pid = pid;
    m_running = true;
    m_notifier = new QSocketNotifier(m_master, QSocketNotifier::Read, this);
    connect(m_notifier, &QSocketNotifier::activated, this, &PtyRunner::readReady);
    return true;
#else
    Q_UNUSED(workdir);
    emit output(QStringLiteral("Flux Red tools need Linux.\n"));
    emit finished(127, QStringLiteral("unsupported"));
    return false;
#endif
}

void PtyRunner::readReady()
{
#ifdef Q_OS_LINUX
    if (m_master < 0) return;
    char buf[4096];
    for (;;) {
        const ssize_t n = ::read(m_master, buf, sizeof(buf));
        if (n > 0) {
            emit output(QString::fromUtf8(buf, static_cast<int>(n)));
        } else if (n == 0) {
            int st = 0;
            if (m_pid > 0) { ::waitpid(static_cast<pid_t>(m_pid), &st, 0); m_pid = -1; }
            const bool exited = WIFEXITED(st);
            const bool signalled = WIFSIGNALED(st);
            const int code = exited ? WEXITSTATUS(st) : (signalled ? 128 + WTERMSIG(st) : 0);
            finish(code, exited && code == 0 ? QStringLiteral("done") : QStringLiteral("failed"));
            return;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
            return;
        } else if (errno == EINTR) {
            continue;
        } else {
            finish(-1, QStringLiteral("failed"));
            return;
        }
    }
#endif
}

void PtyRunner::writeInput(const QByteArray &data)
{
#ifdef Q_OS_LINUX
    if (m_master >= 0) {
        const ssize_t ignored = ::write(m_master, data.constData(), static_cast<size_t>(data.size()));
        Q_UNUSED(ignored);
    }
#else
    Q_UNUSED(data);
#endif
}

void PtyRunner::terminate()
{
    if (!m_running) return;
#ifdef Q_OS_LINUX
    if (m_pid > 0) {
        ::kill(static_cast<pid_t>(m_pid), SIGTERM);
        QTimer::singleShot(1200, this, [this] {
            if (m_running && m_pid > 0) {
                ::kill(static_cast<pid_t>(m_pid), SIGKILL);
            }
            finish(143, QStringLiteral("stopped"));
        });
    }
#endif
}

} // namespace flux::red
