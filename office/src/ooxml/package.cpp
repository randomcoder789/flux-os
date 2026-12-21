#include "ooxml/package.h"
#include "ooxml/xml.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTemporaryFile>
#include <QIODevice>
#include <zip.h>
#include <cstdio>
#include <cstring>

namespace flux::ooxml {

namespace {
constexpr int kMaxEntries = 5000;
constexpr qint64 kMaxEntry = 128 * 1024 * 1024;
constexpr qint64 kMaxTotal = 512 * 1024 * 1024;
}

bool Package::isEncryptedOoxml(const QString &path)
{
    // Encrypted OOXML is an OLE compound file, not a ZIP. Check the magic bytes.
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return false;
    QByteArray head = f.read(8);
    return head.startsWith(QByteArray::fromHex("D0CF11E0A1B11AE1"));
}

bool Package::read(const QString &path, QString *error)
{
    m_entries.clear();
    int zerr = 0;
    zip_t *za = zip_open(QFile::encodeName(path).constData(), ZIP_RDONLY, &zerr);
    if (!za) {
        if (error) *error = QStringLiteral("Not a readable ZIP package");
        return false;
    }
    zip_int64_t count = zip_get_num_entries(za, 0);
    if (count <= 0 || count > kMaxEntries) {
        zip_close(za);
        if (error) *error = QStringLiteral("ZIP entry count is outside the safe limit");
        return false;
    }
    qint64 total = 0;
    for (zip_int64_t i = 0; i < count; ++i) {
        zip_stat_t st;
        zip_stat_init(&st);
        if (zip_stat_index(za, i, 0, &st) != 0 || !(st.valid & ZIP_STAT_SIZE) || !(st.valid & ZIP_STAT_NAME)) {
            zip_close(za);
            if (error) *error = QStringLiteral("Bad ZIP entry");
            return false;
        }
        if (st.size < 0 || st.size > kMaxEntry || total + st.size > kMaxTotal) {
            zip_close(za);
            if (error) *error = QStringLiteral("ZIP package is too large");
            return false;
        }
        total += st.size;
        QString name = QString::fromUtf8(st.name);
        if (name.contains(QLatin1String("..")) || name.startsWith(QLatin1Char('/')) || name.contains(QLatin1Char('\\'))) {
            zip_close(za);
            if (error) *error = QStringLiteral("Unsafe ZIP path");
            return false;
        }
        zip_file_t *zf = zip_fopen_index(za, i, 0);
        if (!zf) { zip_close(za); if (error) *error = QStringLiteral("Cannot open ZIP entry"); return false; }
        QByteArray data;
        data.resize(int(st.size));
        int got = 0;
        while (got < int(st.size)) {
            zip_int64_t r = zip_fread(zf, data.data() + got, size_t(int(st.size) - got));
            if (r <= 0) break;
            got += int(r);
        }
        zip_fclose(zf);
        if (got != int(st.size)) {
            zip_close(za);
            if (error) *error = QStringLiteral("Truncated ZIP entry");
            return false;
        }
        if (!name.endsWith(QLatin1Char('/'))) m_entries.insert(name, data);
    }
    zip_close(za);
    return true;
}

bool Package::has(const QString &name) const { return m_entries.contains(name); }
QByteArray Package::entry(const QString &name) const { return m_entries.value(name); }
void Package::setEntry(const QString &name, const QByteArray &data) { m_entries.insert(name, data); }
void Package::removeEntry(const QString &name) { m_entries.remove(name); }
QStringList Package::names() const { return m_entries.keys(); }

bool Package::writeAtomic(const QString &path, const QMap<QString, QByteArray> &entries, QString *error)
{
    if (entries.isEmpty()) { if (error) *error = QStringLiteral("Nothing to write"); return false; }
    if (entries.size() > kMaxEntries) { if (error) *error = QStringLiteral("Too many parts"); return false; }
    QFileInfo fi(path);
    QDir dir = fi.absoluteDir();
    if (!dir.exists()) { if (error) *error = QStringLiteral("Folder does not exist"); return false; }
    QString tmp = fi.absoluteFilePath() + QStringLiteral(".flux-office.tmp");
    QFile::remove(tmp);
    int zerr = 0;
    zip_t *za = zip_open(QFile::encodeName(tmp).constData(), ZIP_CREATE | ZIP_TRUNCATE, &zerr);
    if (!za) { if (error) *error = QStringLiteral("Cannot create ZIP file"); return false; }
    for (auto it = entries.constBegin(); it != entries.constEnd(); ++it) {
        const QByteArray &data = it.value();
        zip_source_t *src = zip_source_buffer(za, data.constData(), size_t(data.size()), 0);
        if (!src || zip_file_add(za, it.key().toUtf8().constData(), src, ZIP_FL_OVERWRITE | ZIP_FL_ENC_UTF_8) < 0) {
            if (src) zip_source_free(src);
            zip_close(za);
            QFile::remove(tmp);
            if (error) *error = QStringLiteral("Cannot add ZIP part");
            return false;
        }
    }
    if (zip_close(za) != 0) {
        QFile::remove(tmp);
        if (error) *error = QStringLiteral("Cannot finish ZIP file");
        return false;
    }
    {
        QFile tf(tmp);
        if (!tf.open(QIODevice::ReadWrite) || !tf.flush()) {
            tf.close();
            QFile::remove(tmp);
            if (error) *error = QStringLiteral("Cannot flush saved file");
            return false;
        }
        tf.close();
    }
    Package check;
    QString verifyError;
    if (!check.read(tmp, &verifyError) || check.size() != entries.size()) {
        QFile::remove(tmp);
        if (error) *error = QStringLiteral("Saved file did not validate: ") + verifyError;
        return false;
    }
    for (auto it = entries.constBegin(); it != entries.constEnd(); ++it) {
        if (check.entry(it.key()) != it.value()) {
            QFile::remove(tmp);
            if (error) *error = QStringLiteral("Saved file changed data during validation");
            return false;
        }
    }
    if (std::rename(QFile::encodeName(tmp).constData(), QFile::encodeName(path).constData()) != 0) {
        QFile::remove(tmp);
        if (error) *error = QStringLiteral("Cannot replace the original file");
        return false;
    }
    return true;
}

QString Package::mainPart(const Package &pkg, QString *error, QString *contentType)
{
    QByteArray rels = pkg.entry(QStringLiteral("_rels/.rels"));
    if (rels.isEmpty()) { if (error) *error = QStringLiteral("Missing package relationships"); return QString(); }
    QString perr;
    xmlDocPtr doc = xml::parse(rels, &perr);
    if (!doc) { if (error) *error = perr; return QString(); }
    QString target;
    for (xmlNodePtr rel : xml::children(xmlDocGetRootElement(doc), "Relationship")) {
        QString type = xml::attr(rel, "Type");
        if (type.endsWith(QLatin1String("/officeDocument"))) {
            target = xml::resolveTarget(QString(), xml::attr(rel, "Target"));
            break;
        }
    }
    xmlFreeDoc(doc);
    if (target.isEmpty()) { if (error) *error = QStringLiteral("Missing office document relationship"); return QString(); }
    if (!pkg.has(target)) { if (error) *error = QStringLiteral("Missing main document part"); return QString(); }
    if (contentType) {
        QByteArray types = pkg.entry(QStringLiteral("[Content_Types].xml"));
        xmlDocPtr cdoc = xml::parse(types);
        if (cdoc) {
            for (xmlNodePtr ov : xml::children(xmlDocGetRootElement(cdoc), "Override")) {
                if ((QStringLiteral("/") + target) == xml::attr(ov, "PartName")) {
                    *contentType = xml::attr(ov, "ContentType");
                    break;
                }
            }
            xmlFreeDoc(cdoc);
        }
    }
    return target;
}

QMap<QString, QString> Package::relationships(const Package &pkg, const QString &part, QString *error)
{
    QMap<QString, QString> out;
    QByteArray rels = pkg.entry(xml::relsPath(part));
    if (rels.isEmpty()) return out;
    QString perr;
    xmlDocPtr doc = xml::parse(rels, &perr);
    if (!doc) { if (error) *error = perr; return out; }
    for (xmlNodePtr rel : xml::children(xmlDocGetRootElement(doc), "Relationship")) {
        QString id = xml::attr(rel, "Id");
        QString target = xml::resolveTarget(part, xml::attr(rel, "Target"));
        if (xml::attr(rel, "TargetMode") != QLatin1String("External")) out.insert(id, target);
    }
    xmlFreeDoc(doc);
    return out;
}

bool Package::isMacroEnabled(const Package &pkg)
{
    QString types = QString::fromUtf8(pkg.entry(QStringLiteral("[Content_Types].xml")));
    return types.contains(QLatin1String("macroEnabled"), Qt::CaseInsensitive)
        || types.contains(QLatin1String("vbaproject"), Qt::CaseInsensitive)
        || pkg.has(QStringLiteral("word/vbaProject.bin"))
        || pkg.has(QStringLiteral("xl/vbaProject.bin"))
        || pkg.has(QStringLiteral("ppt/vbaProject.bin"));
}

} // namespace flux::ooxml
