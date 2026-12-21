#pragma once
#include <QByteArray>
#include <QJsonObject>
#include <QString>

namespace flux::ai {

QString runtimeDir();
QString socketPath();
QString adminSocketPath();
QString actionSocketPath();
QString contextDir();
QString stateDir();
QString dataDir();
bool ensurePrivateDir(const QString &path);
bool sendLine(const QString &socketPath, const QJsonObject &request, int timeoutMs = 15000, QByteArray *response = nullptr);
QJsonObject parseObject(const QByteArray &line);

} // namespace flux::ai
