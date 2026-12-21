#include "socketclient.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QStandardPaths>
#include <QFileDevice>
#include <unistd.h>

namespace flux::ai {

QString runtimeDir()
{
    QString dir = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (dir.isEmpty()) dir = QDir::tempPath() + QStringLiteral("/flux-runtime-") + QString::number(::getuid());
    return QDir(dir).filePath(QStringLiteral("flux/ai"));
}

QString socketPath() { return QDir(runtimeDir()).filePath(QStringLiteral("ai.sock")); }
QString adminSocketPath() { return QDir(runtimeDir()).filePath(QStringLiteral("control.sock")); }
QString actionSocketPath() { return QDir(runtimeDir()).filePath(QStringLiteral("action.sock")); }
QString contextDir() { return QDir(runtimeDir()).filePath(QStringLiteral("context")); }
QString stateDir()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation)).filePath(QStringLiteral("flux/ai"));
}
QString dataDir()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)).filePath(QStringLiteral("flux/ai"));
}

bool ensurePrivateDir(const QString &path)
{
    if (!QDir().mkpath(path)) return false;
    QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
    return true;
}

QJsonObject parseObject(const QByteArray &line)
{
    return QJsonDocument::fromJson(line).object();
}

bool sendLine(const QString &path, const QJsonObject &request, int timeoutMs, QByteArray *response)
{
    QLocalSocket s;
    s.connectToServer(path);
    if (!s.waitForConnected(3000)) return false;
    QByteArray out = QJsonDocument(request).toJson(QJsonDocument::Compact);
    out.append('\n');
    s.write(out);
    if (!s.waitForBytesWritten(3000)) return false;
    QByteArray all;
    while (s.waitForReadyRead(timeoutMs)) {
        all += s.readAll();
        if (all.contains('\n')) break;
    }
    all += s.readAll();
    if (response) *response = all;
    return true;
}

} // namespace flux::ai
