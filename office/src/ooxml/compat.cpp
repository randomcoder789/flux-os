#include "ooxml/compat.h"
#include <QRegularExpression>
#include <QChar>

namespace flux::ooxml {

QString cellRef(int row, int col)
{
    QString letters;
    int c = col + 1;
    while (c > 0) {
        int rem = (c - 1) % 26;
        letters.prepend(QChar('A' + rem));
        c = (c - 1) / 26;
    }
    return letters + QString::number(row + 1);
}

bool parseCellRef(const QString &ref, int *row, int *col)
{
    static const QRegularExpression re(QStringLiteral("^\\$?([A-Za-z]{1,3})\\$?([0-9]{1,7})$"));
    auto m = re.match(ref);
    if (!m.hasMatch()) return false;
    QString letters = m.captured(1).toUpper();
    int c = 0;
    for (QChar ch : letters) c = c * 26 + (ch.unicode() - 'A' + 1);
    bool ok = false;
    int r = m.captured(2).toInt(&ok);
    if (!ok || r < 1 || c < 1) return false;
    *row = r - 1; *col = c - 1;
    return true;
}

} // namespace flux::ooxml
