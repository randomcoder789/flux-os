#include "xlsx/model.h"
#include "formula/eval.h"
#include "ooxml/compat.h"
#include <cmath>

namespace flux::xlsx {

flux::formula::Value Cell::value() const
{
    switch (kind) {
    case Empty: return flux::formula::Value::empty();
    case Number: return flux::formula::Value::num(number);
    case Text: return flux::formula::Value::str(text);
    case Bool: return flux::formula::Value::makeBool(boolean);
    case Error: return flux::formula::Value::err(error);
    }
    return flux::formula::Value::empty();
}

void Cell::setValue(const flux::formula::Value &v)
{
    switch (v.type) {
    case flux::formula::Value::Empty: kind = Empty; number = 0; text.clear(); break;
    case flux::formula::Value::Number: kind = Number; number = v.number; text.clear(); break;
    case flux::formula::Value::Text: kind = Text; text = v.text; number = 0; break;
    case flux::formula::Value::Bool: kind = Bool; boolean = v.boolean; number = 0; text.clear(); break;
    case flux::formula::Value::Error: kind = Error; error = v.error; number = 0; text.clear(); break;
    }
}

QString Cell::display() const
{
    switch (kind) {
    case Empty: return QString();
    case Number: {
        if (std::fabs(number - std::round(number)) < 1e-10 && std::fabs(number) < 1e15)
            return QString::number(qint64(std::llround(number)));
        return QString::number(number, 'g', 12);
    }
    case Text: return text;
    case Bool: return boolean ? QStringLiteral("TRUE") : QStringLiteral("FALSE");
    case Error: return error;
    }
    return QString();
}

Cell &Sheet::cell(int row, int col)
{
    auto key = qMakePair(row, col);
    auto it = cells.find(key);
    if (it == cells.end()) return *cells.insert(key, Cell());
    return it.value();
}

const Cell *Sheet::find(int row, int col) const
{
    auto it = cells.constFind(qMakePair(row, col));
    return it == cells.constEnd() ? nullptr : &it.value();
}

int Sheet::maxRow() const
{
    int m = -1;
    for (auto it = cells.constBegin(); it != cells.constEnd(); ++it) m = qMax(m, it.key().first);
    return m;
}

int Sheet::maxCol() const
{
    int m = -1;
    for (auto it = cells.constBegin(); it != cells.constEnd(); ++it) m = qMax(m, it.key().second);
    return m;
}

Sheet *Workbook::sheet(const QString &name)
{
    for (auto &s : sheets) if (s.name == name) return &s;
    return nullptr;
}

int Workbook::sheetIndex(const QString &name) const
{
    for (int i = 0; i < sheets.size(); ++i) if (sheets[i].name.compare(name, Qt::CaseInsensitive) == 0) return i;
    return -1;
}

bool Workbook::hasAnyFormula() const
{
    for (const auto &s : sheets) for (const auto &c : s.cells) if (!c.formula.isEmpty()) return true;
    return false;
}

flux::formula::Value WorkbookContext::cellValue(const QString &sheetName, int row, int col)
{
    int idx = m_wb.sheetIndex(sheetName);
    if (idx < 0) return flux::formula::Value::err(QStringLiteral("#REF!"));
    Sheet &s = m_wb.sheets[idx];
    const Cell *c = s.find(row, col);
    if (!c) return flux::formula::Value::empty();
    if (c->formula.isEmpty()) return c->value();
    flux::formula::Value out;
    if (!m_wb.evaluateCell(s.name, row, col, &out, m_visiting, m_memo)) return c->value();
    return out;
}

bool WorkbookContext::cellUnsupported(const QString &sheetName, int row, int col)
{
    int idx = m_wb.sheetIndex(sheetName);
    if (idx < 0) return false;
    const Cell *c = m_wb.sheets[idx].find(row, col);
    return c && c->unsupported;
}

static bool cellEquals(const Cell &a, const Cell &b)
{
    if (a.kind != b.kind || a.number != b.number || a.text != b.text || a.boolean != b.boolean || a.error != b.error) return false;
    if (a.formula != b.formula || a.unsupported != b.unsupported || a.stale != b.stale) return false;
    return true;
}

bool Workbook::evaluateCell(const QString &sheetName, int row, int col, flux::formula::Value *out,
                            QSet<QString> &visiting, QMap<QString, flux::formula::Value> &memo)
{
    QString key = sheetName + QLatin1Char('!') + ooxml::cellRef(row, col);
    auto mit = memo.constFind(key);
    if (mit != memo.constEnd()) { *out = mit.value(); return true; }
    int idx = sheetIndex(sheetName);
    if (idx < 0) { *out = flux::formula::Value::err(QStringLiteral("#REF!")); return false; }
    Cell &c = sheets[idx].cell(row, col);
    if (c.formula.isEmpty() || c.unsupported) { *out = c.value(); return true; }
    if (visiting.contains(key)) {
        circular = true;
        *out = c.value();
        return false;
    }
    visiting.insert(key);
    flux::formula::Value cached = c.value();
    WorkbookContext ctx(*this, sheetName, row, col, visiting, memo);
    flux::formula::EvalResult r = flux::formula::evaluateFormula(c.formula, sheetName, ctx);
    visiting.remove(key);
    if (r.unsupported) {
        c.unsupported = true;
        c.stale = true;
        if (!r.message.isEmpty() && !warnings.contains(r.message)) warnings << r.message;
        c.setValue(cached);
        *out = cached;
        return true;
    }
    if (circular) {
        c.setValue(cached);
        c.stale = true;
        if (!warnings.contains(QStringLiteral("Circular reference"))) warnings << QStringLiteral("Circular reference");
        *out = cached;
        return true;
    }
    c.setValue(r.value);
    c.dirty = true;
    memo.insert(key, r.value);
    *out = r.value;
    return true;
}

void Workbook::recalculate()
{
    if (readOnly) return;
    for (Sheet &s : sheets) {
        for (auto it = s.cells.begin(); it != s.cells.end(); ++it) {
            if (it.value().formula.isEmpty() || it.value().unsupported) continue;
            QSet<QString> visiting;
            QMap<QString, flux::formula::Value> memo;
            circular = false;
            flux::formula::Value v;
            evaluateCell(s.name, it.key().first, it.key().second, &v, visiting, memo);
        }
    }
}

Workbook newXlsx()
{
    Workbook wb;
    wb.opened = true;
    wb.dirty = true;
    Sheet s;
    s.name = QStringLiteral("Sheet1");
    s.part = QStringLiteral("xl/worksheets/sheet1.xml");
    wb.sheets << s;
    return wb;
}

} // namespace flux::xlsx
