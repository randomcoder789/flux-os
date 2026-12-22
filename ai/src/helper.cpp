#include "socketclient.h"

#include <QCoreApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QSettings>
#include <QTimer>
#include <QUrl>
#include <QDir>
#include <QFileDevice>
#include <QIODevice>
#include <QObject>

using namespace flux::ai;

static constexpr int kIdleMs = 5 * 60 * 1000;

static QString readKeyFromKeyring()
{
    QProcess p;
    p.start(QStringLiteral("secret-tool"), {QStringLiteral("lookup"), QStringLiteral("service"), QStringLiteral("flux-ai"),
                                             QStringLiteral("key"), QStringLiteral("openrouter")});
    if (!p.waitForFinished(8000)) { p.kill(); return QString(); }
    if (p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) return QString();
    return QString::fromUtf8(p.readAllStandardOutput()).trimmed();
}

static QString modelFromConfig()
{
    QString model = qEnvironmentVariable("FLUX_AI_MODEL");
    if (!model.isEmpty()) return model;
    QFile f(QDir::home().filePath(QStringLiteral(".config/flux/ai.toml")));
    if (f.open(QIODevice::ReadOnly)) {
        while (!f.atEnd()) {
            const QString line = QString::fromUtf8(f.readLine()).trimmed();
            if (line.startsWith(QStringLiteral("model")) && line.contains(QLatin1Char('='))) {
                QString v = line.section(QLatin1Char('='), 1).trimmed();
                if (v.startsWith(QLatin1Char('"')) && v.endsWith(QLatin1Char('"'))) v = v.mid(1, v.size() - 2);
                if (!v.isEmpty()) return v;
            }
        }
    }
    return QStringLiteral("openai/gpt-4o-mini");
}

class Helper : public QObject {
    Q_OBJECT
public:
    explicit Helper(QObject *parent = nullptr) : QObject(parent)
    {
        m_idle.setSingleShot(true);
        m_idle.setInterval(kIdleMs);
        connect(&m_idle, &QTimer::timeout, qApp, &QCoreApplication::quit);
    }

    bool start()
    {
        ensurePrivateDir(QDir(runtimeDir()).absolutePath());
        const QString path = socketPath();

        // One helper per user. If another one answers, leave at once.
        QLocalSocket probe;
        probe.connectToServer(path);
        if (probe.waitForConnected(250)) return false;

        QLocalServer::removeServer(path);
        m_server.setSocketOptions(QLocalServer::UserAccessOption);
        if (!m_server.listen(path)) return false;
        QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        connect(&m_server, &QLocalServer::newConnection, this, &Helper::newConnection);
        m_idle.start();
        return true;
    }

private slots:
    void newConnection()
    {
        while (QLocalSocket *sock = m_server.nextPendingConnection()) {
            m_idle.start();
            connect(sock, &QLocalSocket::readyRead, this, [this, sock] {
                if (!sock->canReadLine()) return;
                const QByteArray line = sock->readLine().trimmed();
                const QJsonObject req = parseObject(line);
                const QString cmd = req.value(QStringLiteral("cmd")).toString();
                if (cmd == QStringLiteral("ping")) {
                    send(sock, QJsonObject{{QStringLiteral("ok"), true}, {QStringLiteral("service"), QStringLiteral("flux-ai-helper")}});
                    sock->disconnectFromServer();
                    return;
                }
                if (cmd == QStringLiteral("ask")) {
                    handleAsk(sock, req);
                    return;
                }
                send(sock, QJsonObject{{QStringLiteral("error"), QStringLiteral("unknown command")}});
                sock->disconnectFromServer();
            });
            connect(sock, &QLocalSocket::disconnected, sock, &QObject::deleteLater);
        }
    }

private:
    QLocalServer m_server;
    QTimer m_idle;
    QNetworkAccessManager m_nam;

    static void send(QLocalSocket *sock, const QJsonObject &obj)
    {
        if (!sock || sock->state() != QLocalSocket::ConnectedState) return;
        sock->write(QJsonDocument(obj).toJson(QJsonDocument::Compact) + '\n');
        sock->flush();
    }

    void handleAsk(QLocalSocket *sock, const QJsonObject &req)
    {
        m_idle.start();
        const QString key = readKeyFromKeyring();
        if (key.isEmpty()) {
            send(sock, QJsonObject{{QStringLiteral("error"), QStringLiteral("No OpenRouter key in the system keyring. Run flux ai setup.")}});
            sock->disconnectFromServer();
            return;
        }
        QJsonObject payload;
        payload.insert(QStringLiteral("model"), req.value(QStringLiteral("model")).toString(modelFromConfig()));
        payload.insert(QStringLiteral("messages"), req.value(QStringLiteral("messages")).toArray());
        payload.insert(QStringLiteral("stream"), true);
        payload.insert(QStringLiteral("max_tokens"), 1400);

        QNetworkRequest netReq(QUrl(QStringLiteral("https://openrouter.ai/api/v1/chat/completions")));
        netReq.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        netReq.setRawHeader("Authorization", QByteArray("Bearer ") + key.toUtf8());
        netReq.setRawHeader("HTTP-Referer", "https://flux.local");
        netReq.setRawHeader("X-Title", "Flux OS");
        netReq.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);

        QNetworkReply *reply = m_nam.post(netReq, QJsonDocument(payload).toJson(QJsonDocument::Compact));
        auto *buf = new QByteArray;
        auto *done = new bool(false);

        connect(sock, &QLocalSocket::disconnected, reply, [reply] {
            // The finished handler owns buf and done; just stop the request if the client left.
            reply->abort();
        });
        connect(reply, &QNetworkReply::readyRead, this, [this, reply, sock, buf, done] {
            buf->append(reply->readAll());
            for (;;) {
                const int nl = buf->indexOf('\n');
                if (nl < 0) break;
                const QByteArray line = buf->left(nl).trimmed();
                buf->remove(0, nl + 1);
                if (line.isEmpty() || !line.startsWith("data:")) continue;
                const QByteArray data = line.mid(5).trimmed();
                if (data == "[DONE]") {
                    if (!*done) { *done = true; send(sock, QJsonObject{{QStringLiteral("done"), true}}); sock->disconnectFromServer(); }
                    continue;
                }
                const QJsonObject ev = parseObject(data);
                const QJsonArray choices = ev.value(QStringLiteral("choices")).toArray();
                if (!choices.isEmpty()) {
                    const QJsonObject delta = choices.first().toObject().value(QStringLiteral("delta")).toObject();
                    const QString text = delta.value(QStringLiteral("content")).toString();
                    if (!text.isEmpty()) send(sock, QJsonObject{{QStringLiteral("delta"), text}});
                }
            }
        });
        connect(reply, &QNetworkReply::finished, this, [this, reply, sock, buf, done] {
            if (!*done) {
                *done = true;
                if (reply->error() != QNetworkReply::NoError && reply->error() != QNetworkReply::OperationCanceledError) {
                    QByteArray body = reply->readAll();
                    QString msg = reply->errorString();
                    const QJsonObject errObj = parseObject(body).value(QStringLiteral("error")).toObject();
                    if (!errObj.value(QStringLiteral("message")).toString().isEmpty()) msg = errObj.value(QStringLiteral("message")).toString();
                    send(sock, QJsonObject{{QStringLiteral("error"), msg}});
                } else {
                    send(sock, QJsonObject{{QStringLiteral("done"), true}});
                }
                sock->disconnectFromServer();
            }
            reply->deleteLater();
            delete buf;
            delete done;
        });
    }
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-ai-helper"));
    Helper h;
    if (!h.start()) return 0;
    return app.exec();
}

#include "helper.moc"
