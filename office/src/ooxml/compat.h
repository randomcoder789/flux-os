#pragma once
#include <QString>
#include <QStringList>

namespace flux::ooxml {

struct Compat {
    bool readOnly = false;
    QStringList warnings;
    void warn(const QString &text) { readOnly = true; if (!warnings.contains(text)) warnings << text; }
    QString summary() const { return warnings.join(QStringLiteral("; ")); }
};

QString cellRef(int row, int col);
bool parseCellRef(const QString &ref, int *row, int *col);

} // namespace flux::ooxml
