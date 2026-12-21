#include "store.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>
#include <QStringList>
#include <QByteArray>
#include <QFileDevice>
#include <QIODevice>
#include <sqlite3.h>

namespace flux::red {

static constexpr int kMaxOutput = 2 * 1024 * 1024;

static QString nowIso()
{
    return QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
}

Store::Store(const QString &path)
{
    open(path);
}

Store::~Store()
{
    if (m_db) sqlite3_close(m_db);
}

void Store::setError(const QString &prefix)
{
    m_error = prefix + QStringLiteral(": ") + QString::fromUtf8(sqlite3_errmsg(m_db));
}

bool Store::exec(const QString &sql)
{
    char *err = nullptr;
    if (sqlite3_exec(m_db, sql.toUtf8().constData(), nullptr, nullptr, &err) != SQLITE_OK) {
        m_error = QString::fromUtf8(err ? err : "sqlite error");
        sqlite3_free(err);
        return false;
    }
    return true;
}

bool Store::open(const QString &path)
{
    if (m_db) { sqlite3_close(m_db); m_db = nullptr; }
    m_path = path;
    if (m_path.isEmpty()) {
        const QString base = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
        m_path = QDir(base.isEmpty() ? QDir::homePath() + QStringLiteral("/.local/share") : base)
                     .filePath(QStringLiteral("flux/red/red.db"));
    }
    QDir().mkpath(QFileInfo(m_path).absolutePath());
    if (sqlite3_open_v2(m_path.toUtf8().constData(), &m_db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nullptr) != SQLITE_OK) {
        setError(QStringLiteral("cannot open database"));
        if (m_db) { sqlite3_close(m_db); m_db = nullptr; }
        return false;
    }
    QFile::setPermissions(m_path, QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    exec(QStringLiteral("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;"));
    exec(QStringLiteral("CREATE TABLE IF NOT EXISTS runs(id INTEGER PRIMARY KEY AUTOINCREMENT, tool TEXT NOT NULL, command TEXT NOT NULL, started TEXT NOT NULL, ended TEXT, status TEXT NOT NULL DEFAULT 'running', exit_code INTEGER, output TEXT NOT NULL DEFAULT '');"));
    exec(QStringLiteral("CREATE TABLE IF NOT EXISTS findings(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, severity TEXT NOT NULL, target TEXT, evidence TEXT, notes TEXT, created TEXT NOT NULL);"));
    exec(QStringLiteral("CREATE TABLE IF NOT EXISTS scopes(id INTEGER PRIMARY KEY AUTOINCREMENT, program TEXT NOT NULL, asset TEXT NOT NULL, rules TEXT, notes TEXT, in_scope INTEGER NOT NULL DEFAULT 1);"));
    exec(QStringLiteral("CREATE TABLE IF NOT EXISTS evidence(id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT NOT NULL, sha256 TEXT NOT NULL, note TEXT, added TEXT NOT NULL);"));
    exec(QStringLiteral("CREATE TABLE IF NOT EXISTS audit(id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, actor TEXT NOT NULL, action TEXT NOT NULL, detail TEXT);"));
    return true;
}

qint64 Store::startRun(const QString &tool, const QString &command)
{
    if (!m_db) return 0;
    sqlite3_stmt *st = nullptr;
    const char *sql = "INSERT INTO runs(tool,command,started,status) VALUES(?,?,?,'running');";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return 0;
    sqlite3_bind_text(st, 1, tool.toUtf8().constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, command.toUtf8().constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, nowIso().toUtf8().constData(), -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_finalize(st);
    return sqlite3_last_insert_rowid(m_db);
}

void Store::appendOutput(qint64 runId, const QString &chunk)
{
    if (!m_db || runId <= 0) return;
    sqlite3_stmt *st = nullptr;
    const char *sql = "UPDATE runs SET output = substr(output || ?, 1, ?) WHERE id = ?;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return;
    const QByteArray data = chunk.toUtf8();
    sqlite3_bind_text(st, 1, data.constData(), data.size(), SQLITE_TRANSIENT);
    sqlite3_bind_int(st, 2, kMaxOutput);
    sqlite3_bind_int64(st, 3, runId);
    sqlite3_step(st);
    sqlite3_finalize(st);
}

void Store::finishRun(qint64 runId, int exitCode, const QString &status)
{
    if (!m_db || runId <= 0) return;
    sqlite3_stmt *st = nullptr;
    const char *sql = "UPDATE runs SET ended=?, exit_code=?, status=? WHERE id=?;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return;
    const QByteArray ended = nowIso().toUtf8();
    const QByteArray stat = status.toUtf8();
    sqlite3_bind_text(st, 1, ended.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(st, 2, exitCode);
    sqlite3_bind_text(st, 3, stat.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_int64(st, 4, runId);
    sqlite3_step(st);
    sqlite3_finalize(st);
}

QVector<RunRecord> Store::recentRuns(int limit)
{
    QVector<RunRecord> out;
    if (!m_db) return out;
    sqlite3_stmt *st = nullptr;
    const char *sql = "SELECT id,tool,command,started,coalesce(ended,''),status,coalesce(exit_code,-1),output FROM runs ORDER BY id DESC LIMIT ?;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return out;
    sqlite3_bind_int(st, 1, limit);
    while (sqlite3_step(st) == SQLITE_ROW) {
        RunRecord r;
        r.id = sqlite3_column_int64(st, 0);
        r.tool = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 1)));
        r.command = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 2)));
        r.started = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 3)));
        r.ended = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 4)));
        r.status = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 5)));
        r.exitCode = sqlite3_column_int(st, 6);
        r.output = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 7)));
        out.append(r);
    }
    sqlite3_finalize(st);
    return out;
}

qint64 Store::addFinding(const QString &title, const QString &severity, const QString &target,
                         const QString &evidence, const QString &notes)
{
    if (!m_db) return 0;
    sqlite3_stmt *st = nullptr;
    const char *sql = "INSERT INTO findings(title,severity,target,evidence,notes,created) VALUES(?,?,?,?,?,?);";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) { setError(QStringLiteral("add finding")); return 0; }
    const QByteArray t = title.toUtf8(), s = severity.toUtf8(), tg = target.toUtf8(), e = evidence.toUtf8(), n = notes.toUtf8(), d = nowIso().toUtf8();
    sqlite3_bind_text(st, 1, t.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, s.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, tg.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, e.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 5, n.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 6, d.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_finalize(st);
    return sqlite3_last_insert_rowid(m_db);
}

QVector<Finding> Store::findings()
{
    QVector<Finding> out;
    if (!m_db) return out;
    sqlite3_stmt *st = nullptr;
    const char *sql = "SELECT id,title,severity,coalesce(target,''),coalesce(evidence,''),coalesce(notes,''),created FROM findings ORDER BY id DESC;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return out;
    while (sqlite3_step(st) == SQLITE_ROW) {
        Finding f;
        f.id = sqlite3_column_int64(st, 0);
        f.title = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 1)));
        f.severity = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 2)));
        f.target = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 3)));
        f.evidence = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 4)));
        f.notes = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 5)));
        f.created = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 6)));
        out.append(f);
    }
    sqlite3_finalize(st);
    return out;
}

bool Store::deleteFinding(qint64 id)
{
    if (!m_db) return false;
    sqlite3_stmt *st = nullptr;
    if (sqlite3_prepare_v2(m_db, "DELETE FROM findings WHERE id=?;", -1, &st, nullptr) != SQLITE_OK) return false;
    sqlite3_bind_int64(st, 1, id);
    const bool ok = sqlite3_step(st) == SQLITE_DONE;
    sqlite3_finalize(st);
    return ok;
}

qint64 Store::addScope(const QString &program, const QString &asset, const QString &rules,
                       const QString &notes, bool inScope)
{
    if (!m_db) return 0;
    sqlite3_stmt *st = nullptr;
    const char *sql = "INSERT INTO scopes(program,asset,rules,notes,in_scope) VALUES(?,?,?,?,?);";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return 0;
    const QByteArray p = program.toUtf8(), a = asset.toUtf8(), r = rules.toUtf8(), n = notes.toUtf8();
    sqlite3_bind_text(st, 1, p.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, a.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, r.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, n.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(st, 5, inScope ? 1 : 0);
    sqlite3_step(st);
    sqlite3_finalize(st);
    return sqlite3_last_insert_rowid(m_db);
}

QVector<ScopeEntry> Store::scopes()
{
    QVector<ScopeEntry> out;
    if (!m_db) return out;
    sqlite3_stmt *st = nullptr;
    const char *sql = "SELECT id,program,asset,coalesce(rules,''),coalesce(notes,''),in_scope FROM scopes ORDER BY id DESC;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return out;
    while (sqlite3_step(st) == SQLITE_ROW) {
        ScopeEntry s;
        s.id = sqlite3_column_int64(st, 0);
        s.program = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 1)));
        s.asset = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 2)));
        s.rules = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 3)));
        s.notes = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 4)));
        s.inScope = sqlite3_column_int(st, 5) != 0;
        out.append(s);
    }
    sqlite3_finalize(st);
    return out;
}

bool Store::scopeAllows(const QString &target) const
{
    if (!m_db) return true;
    if (target.trimmed().isEmpty()) return true;
    sqlite3_stmt *st = nullptr;
    const char *sql = "SELECT asset,in_scope FROM scopes;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return true;
    bool anyScope = false;
    bool allowed = false;
    while (sqlite3_step(st) == SQLITE_ROW) {
        anyScope = true;
        const QString asset = QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 0))).trimmed().toLower();
        const bool inScope = sqlite3_column_int(st, 1) != 0;
        if (!asset.isEmpty() && target.toLower().contains(asset)) {
            allowed = inScope;
            if (!inScope) break;
        }
    }
    sqlite3_finalize(st);
    return !anyScope || allowed;
}

bool Store::deleteScope(qint64 id)
{
    if (!m_db) return false;
    sqlite3_stmt *st = nullptr;
    if (sqlite3_prepare_v2(m_db, "DELETE FROM scopes WHERE id=?;", -1, &st, nullptr) != SQLITE_OK) return false;
    sqlite3_bind_int64(st, 1, id);
    const bool ok = sqlite3_step(st) == SQLITE_DONE;
    sqlite3_finalize(st);
    return ok;
}

qint64 Store::addEvidence(const QString &filePath, const QString &note)
{
    if (!m_db) return 0;
    QFile f(filePath);
    if (!f.open(QIODevice::ReadOnly)) { m_error = QStringLiteral("cannot read evidence file"); return 0; }
    const QByteArray hash = QCryptographicHash::hash(f.readAll(), QCryptographicHash::Sha256).toHex();
    f.close();
    sqlite3_stmt *st = nullptr;
    const char *sql = "INSERT INTO evidence(path,sha256,note,added) VALUES(?,?,?,?);";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return 0;
    sqlite3_bind_text(st, 1, filePath.toUtf8().constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, hash.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, note.toUtf8().constData(), -1, SQLITE_TRANSIENT);
    const QByteArray d = nowIso().toUtf8();
    sqlite3_bind_text(st, 4, d.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_finalize(st);
    return sqlite3_last_insert_rowid(m_db);
}

QStringList Store::evidenceList()
{
    QStringList out;
    if (!m_db) return out;
    sqlite3_stmt *st = nullptr;
    if (sqlite3_prepare_v2(m_db, "SELECT path,sha256,coalesce(note,'') FROM evidence ORDER BY id DESC;", -1, &st, nullptr) != SQLITE_OK) return out;
    while (sqlite3_step(st) == SQLITE_ROW) {
        out << QStringLiteral("%1  sha256:%2  %3")
                   .arg(QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 0))),
                        QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 1))),
                        QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 2))));
    }
    sqlite3_finalize(st);
    return out;
}

void Store::audit(const QString &actor, const QString &action, const QString &detail)
{
    if (!m_db) return;
    sqlite3_stmt *st = nullptr;
    const char *sql = "INSERT INTO audit(at,actor,action,detail) VALUES(?,?,?,?);";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return;
    const QByteArray d = nowIso().toUtf8(), a = actor.toUtf8(), ac = action.toUtf8(), de = detail.toUtf8();
    sqlite3_bind_text(st, 1, d.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, a.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 3, ac.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 4, de.constData(), -1, SQLITE_TRANSIENT);
    sqlite3_step(st);
    sqlite3_finalize(st);
}

QStringList Store::auditTail(int limit)
{
    QStringList out;
    if (!m_db) return out;
    sqlite3_stmt *st = nullptr;
    const char *sql = "SELECT at,actor,action,coalesce(detail,'') FROM audit ORDER BY id DESC LIMIT ?;";
    if (sqlite3_prepare_v2(m_db, sql, -1, &st, nullptr) != SQLITE_OK) return out;
    sqlite3_bind_int(st, 1, limit);
    while (sqlite3_step(st) == SQLITE_ROW) {
        out << QStringLiteral("%1  %2  %3  %4")
                   .arg(QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 0))),
                        QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 1))),
                        QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 2))),
                        QString::fromUtf8(reinterpret_cast<const char *>(sqlite3_column_text(st, 3))));
    }
    sqlite3_finalize(st);
    return out;
}

} // namespace flux::red
