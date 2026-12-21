#pragma once

#include <QByteArray>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QSocketNotifier>
#include <QTimer>

class QSocketNotifier;
class QTimer;

namespace flux::red {

class PtyRunner : public QObject {
    Q_OBJECT
public:
    explicit PtyRunner(QObject *parent = nullptr);
    ~PtyRunner() override;

    bool start(const QString &program, const QStringList &args, const QString &workdir = QString());
    void writeInput(const QByteArray &data);
    void terminate();
    bool isRunning() const { return m_running; }
    QString displayCommand() const { return m_display; }

signals:
    void output(const QString &text);
    void finished(int exitCode, const QString &status);

private slots:
    void readReady();

private:
    int m_master = -1;
    qint64 m_pid = -1;
    bool m_running = false;
    QString m_display;
    QSocketNotifier *m_notifier = nullptr;
    void closeMaster();
    void finish(int exitCode, const QString &status);
};

} // namespace flux::red
