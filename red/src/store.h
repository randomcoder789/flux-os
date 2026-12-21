#pragma once
#include <QString>
#include <QVector>
#include <QStringList>

struct sqlite3;

namespace flux::red {

struct RunRecord {
    qint64 id = 0;
    QString tool;
    QString command;
    QString started;
    QString ended;
    QString status;
    int exitCode = -1;
    QString output;
};

struct Finding {
    qint64 id = 0;
    QString title;
    QString severity;
    QString target;
    QString evidence;
    QString notes;
    QString created;
};

struct ScopeEntry {
    qint64 id = 0;
    QString program;
    QString asset;
    QString rules;
    QString notes;
    bool inScope = true;
};

class Store {
public:
    explicit Store(const QString &path = QString());
    ~Store();
    bool open(const QString &path = QString());
    bool isOpen() const { return m_db != nullptr; }
    QString error() const { return m_error; }
    QString path() const { return m_path; }

    qint64 startRun(const QString &tool, const QString &command);
    void appendOutput(qint64 runId, const QString &chunk);
    void finishRun(qint64 runId, int exitCode, const QString &status);
    QVector<RunRecord> recentRuns(int limit = 100);

    qint64 addFinding(const QString &title, const QString &severity, const QString &target,
                      const QString &evidence, const QString &notes);
    QVector<Finding> findings();
    bool deleteFinding(qint64 id);

    qint64 addScope(const QString &program, const QString &asset, const QString &rules,
                    const QString &notes, bool inScope);
    QVector<ScopeEntry> scopes();
    bool scopeAllows(const QString &target) const;
    bool deleteScope(qint64 id);

    qint64 addEvidence(const QString &filePath, const QString &note);
    QStringList evidenceList();

    void audit(const QString &actor, const QString &action, const QString &detail);
    QStringList auditTail(int limit = 50);

private:
    sqlite3 *m_db = nullptr;
    QString m_path;
    QString m_error;
    bool exec(const QString &sql);
    void setError(const QString &prefix);
};

} // namespace flux::red
