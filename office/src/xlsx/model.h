#pragma once
#include "formula/eval.h"
#include "ooxml/package.h"
#include <QList>
#include <QMap>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QPair>

namespace flux::xlsx {

struct Cell {
    enum Kind { Empty, Number, Text, Bool, Error } kind = Empty;
    double number = 0;
    QString text;
    bool boolean = false;
    QString error;
    QString formula;
    QString rawXml;
    int styleId = -1;
    bool unsupported = false;
    bool stale = false;
    bool dirty = false;

    flux::formula::Value value() const;
    void setValue(const flux::formula::Value &v);
    QString display() const;
};

struct Sheet {
    QString name;
    QString part;
    QMap<QPair<int, int>, Cell> cells;
    QStringList merges;
    Cell &cell(int row, int col);
    const Cell *find(int row, int col) const;
    int maxRow() const;
    int maxCol() const;
};

struct Workbook {
    QList<Sheet> sheets;
    QString path;
    QStringList warnings;
    QString error;
    ooxml::Package original;
    bool fromPackage = false;
    bool opened = false;
    bool readOnly = false;
    bool dirty = false;
    bool circular = false;

    Sheet *sheet(const QString &name);
    int sheetIndex(const QString &name) const;

    // Recalculate all cells. Unsupported formulas and their dependants keep cached values.
    void recalculate();
    bool evaluateCell(const QString &sheet, int row, int col, flux::formula::Value *out,
                      QSet<QString> &visiting, QMap<QString, flux::formula::Value> &memo);

    bool hasAnyFormula() const;
};

class WorkbookContext : public flux::formula::EvalContext {
public:
    WorkbookContext(Workbook &wb, const QString &sheet, int row, int col,
                    QSet<QString> &visiting, QMap<QString, flux::formula::Value> &memo)
        : m_wb(wb), m_sheet(sheet), m_row(row), m_col(col), m_visiting(visiting), m_memo(memo) {}
    flux::formula::Value cellValue(const QString &sheet, int row, int col) override;
    bool cellUnsupported(const QString &sheet, int row, int col) override;
    int sheetIndex(const QString &name) override { return m_wb.sheetIndex(name); }
    QString sheetName(int index) override { return index >= 0 && index < m_wb.sheets.size() ? m_wb.sheets[index].name : QString(); }
    int currentRow() const override { return m_row; }
    int currentCol() const override { return m_col; }
private:
    Workbook &m_wb;
    QString m_sheet;
    int m_row, m_col;
    QSet<QString> &m_visiting;
    QMap<QString, flux::formula::Value> &m_memo;
};

bool readXlsx(const QString &path, Workbook &wb);
bool writeXlsx(const QString &path, Workbook &wb, QString *error = nullptr);
Workbook newXlsx();

} // namespace flux::xlsx
