#pragma once
#include <QByteArray>
#include <QMap>
#include <QString>
#include <QStringList>

namespace flux::ooxml {

class Package {
public:
    bool read(const QString &path, QString *error = nullptr);
    bool has(const QString &name) const;
    QByteArray entry(const QString &name) const;
    void setEntry(const QString &name, const QByteArray &data);
    void removeEntry(const QString &name);
    QStringList names() const;
    int size() const { return m_entries.size(); }
    const QMap<QString, QByteArray> &entries() const { return m_entries; }

    static bool writeAtomic(const QString &path, const QMap<QString, QByteArray> &entries, QString *error = nullptr);
    static QString mainPart(const Package &pkg, QString *error = nullptr, QString *contentType = nullptr);
    static QMap<QString, QString> relationships(const Package &pkg, const QString &part, QString *error = nullptr);
    static bool isEncryptedOoxml(const QString &path);
    static bool isMacroEnabled(const Package &pkg);

private:
    QMap<QString, QByteArray> m_entries;
};

} // namespace flux::ooxml
