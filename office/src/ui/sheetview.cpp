#include "ui/sheetview.h"
#include "formula/eval.h"
#include "ooxml/compat.h"
#include <QComboBox>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QRegularExpression>
#include <QSignalBlocker>
#include <QTableWidget>
#include <QVBoxLayout>
#include <QAbstractItemView>
#include <QTableWidgetItem>
#include <cmath>

namespace flux::ui {

SheetView::SheetView(QWidget *parent) : QWidget(parent)
{
    auto *lay = new QVBoxLayout(this);
    lay->setContentsMargins(6, 6, 6, 6);
    auto *top = new QHBoxLayout();
    m_sheets = new QComboBox(this);
    m_sheets->setMinimumHeight(38);
    top->addWidget(new QLabel(QStringLiteral("Sheet:"), this));
    top->addWidget(m_sheets);
    m_cellLabel = new QLabel(QStringLiteral("A1"), this);
    m_cellLabel->setMinimumWidth(60);
    top->addWidget(m_cellLabel);
    m_formula = new QLineEdit(this);
    m_formula->setPlaceholderText(QStringLiteral("Value or formula, for example =SUM(A1:A5)"));
    m_formula->setMinimumHeight(38);
    top->addWidget(m_formula, 1);
    lay->addLayout(top);

    m_table = new QTableWidget(this);
    m_table->setMinimumSize(400, 260);
    m_table->horizontalHeader()->setDefaultSectionSize(110);
    m_table->verticalHeader()->setDefaultSectionSize(32);
    m_table->setSelectionMode(QAbstractItemView::SingleSelection);
    lay->addWidget(m_table, 1);

    connect(m_sheets, &QComboBox::currentIndexChanged, this, [this](int idx) {
        if (m_loading) return;
        m_sheetIndex = idx;
        loadSheet();
    });
    connect(m_table, &QTableWidget::currentCellChanged, this, [this](int, int, int, int) { updateFormulaBar(); });
    connect(m_table, &QTableWidget::itemChanged, this, [this](QTableWidgetItem *item) {
        if (m_loading || !item) return;
        m_table->setCurrentItem(item);
        if (!commitCurrent(item->text())) loadSheet();
    });
    connect(m_formula, &QLineEdit::returnPressed, this, [this] {
        if (m_loading) return;
        if (!commitCurrent(m_formula->text())) loadSheet();
    });
}

void SheetView::setModel(flux::xlsx::Workbook *wb)
{
    m_wb = wb;
    m_sheetIndex = 0;
    m_loading = true;
    m_sheets->clear();
    if (wb) for (const auto &s : wb->sheets) m_sheets->addItem(s.name);
    m_loading = false;
    loadSheet();
}

void SheetView::setReadOnly(bool readOnly)
{
    m_readOnly = readOnly;
    m_table->setEditTriggers(readOnly ? QAbstractItemView::NoEditTriggers : QAbstractItemView::DoubleClicked | QAbstractItemView::EditKeyPressed | QAbstractItemView::AnyKeyPressed);
    m_formula->setReadOnly(readOnly);
}

void SheetView::reload()
{
    if (!m_wb) { m_table->clear(); return; }
    if (m_sheetIndex >= m_wb->sheets.size()) m_sheetIndex = qMax(0, m_wb->sheets.size() - 1);
    loadSheet();
}

int SheetView::currentSheet() const
{
    return m_sheetIndex;
}

void SheetView::loadSheet()
{
    if (!m_wb || m_wb->sheets.isEmpty() || m_sheetIndex < 0 || m_sheetIndex >= m_wb->sheets.size()) {
        m_table->clear(); return;
    }
    m_loading = true;
    flux::xlsx::Sheet &s = m_wb->sheets[m_sheetIndex];
    m_rows = qBound(40, s.maxRow() + 25, 1000);
    m_cols = qBound(16, s.maxCol() + 6, 64);
    m_table->clear();
    m_table->setRowCount(m_rows);
    m_table->setColumnCount(m_cols);
    QStringList headers;
    for (int c = 0; c < m_cols; ++c) headers << ooxml::cellRef(0, c).chopped(int(QString::number(1).size()));
    m_table->setHorizontalHeaderLabels(headers);
    QStringList vheaders;
    for (int r = 0; r < m_rows; ++r) vheaders << QString::number(r + 1);
    m_table->setVerticalHeaderLabels(vheaders);
    for (auto it = s.cells.constBegin(); it != s.cells.constEnd(); ++it) {
        int r = it.key().first, c = it.key().second;
        if (r < 0 || c < 0 || r >= m_rows || c >= m_cols) continue;
        const flux::xlsx::Cell &cell = it.value();
        QString shown = cell.display();
        if (cell.stale && !cell.formula.isEmpty()) shown = QStringLiteral("[not recalculated] ") + shown;
        auto *item = new QTableWidgetItem(shown);
        if (cell.unsupported) item->setFlags(item->flags() & ~Qt::ItemIsEditable);
        item->setTextAlignment((cell.kind == flux::xlsx::Cell::Number) ? (Qt::AlignRight | Qt::AlignVCenter) : (Qt::AlignLeft | Qt::AlignVCenter));
        m_table->setItem(r, c, item);
    }
    if (m_table->rowCount() > 0 && m_table->columnCount() > 0) m_table->setCurrentCell(0, 0);
    m_loading = false;
    updateFormulaBar();
}

flux::xlsx::Cell *SheetView::currentCell()
{
    if (!m_wb || m_wb->sheets.isEmpty()) return nullptr;
    int r = m_table->currentRow(), c = m_table->currentColumn();
    if (r < 0 || c < 0) return nullptr;
    if (m_sheetIndex < 0 || m_sheetIndex >= m_wb->sheets.size()) return nullptr;
    flux::xlsx::Sheet &s = m_wb->sheets[m_sheetIndex];
    const flux::xlsx::Cell *existing = s.find(r, c);
    if (!existing) return nullptr;
    return &s.cell(r, c);
}

void SheetView::updateFormulaBar()
{
    int r = m_table->currentRow(), c = m_table->currentColumn();
    m_cellLabel->setText(r >= 0 && c >= 0 ? ooxml::cellRef(r, c) : QString());
    if (!m_wb || m_wb->sheets.isEmpty() || r < 0 || c < 0 || m_sheetIndex >= m_wb->sheets.size()) {
        m_formula->clear(); return;
    }
    flux::xlsx::Sheet &s = m_wb->sheets[m_sheetIndex];
    const flux::xlsx::Cell *cell = s.find(r, c);
    bool ro = m_readOnly || (cell && cell->unsupported);
    m_formula->setReadOnly(ro);
    if (!cell) { m_formula->clear(); return; }
    m_formula->setText(cell->formula.isEmpty() ? cell->display() : QStringLiteral("=") + cell->formula);
}

bool SheetView::commitCurrent(const QString &input)
{
    if (m_readOnly || !m_wb || m_wb->readOnly) return false;
    int r = m_table->currentRow(), c = m_table->currentColumn();
    if (r < 0 || c < 0 || m_sheetIndex < 0 || m_sheetIndex >= m_wb->sheets.size()) return false;
    flux::xlsx::Sheet &s = m_wb->sheets[m_sheetIndex];
    flux::xlsx::Cell *existing = s.find(r, c) ? &s.cell(r, c) : nullptr;
    if (existing && existing->unsupported) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("This cell uses a formula or feature that Flux Office cannot recalculate safely. It stays read-only."));
        return false;
    }
    flux::xlsx::Cell old;
    bool hadOld = existing != nullptr;
    if (hadOld) old = *existing;

    QString text = input;
    flux::xlsx::Cell &cell = s.cell(r, c);
    if (text.startsWith(QLatin1Char('='))) {
        QString formula = text.mid(1);
        // Unknown functions are rejected before they touch the model.
        bool known = true;
        QString probe = formula;
        QRegularExpression re(QStringLiteral("([A-Za-z_][A-Za-z0-9_.]*)\\s*\\("));
        auto it = re.globalMatch(probe);
        while (it.hasNext()) {
            QString fn = it.next().captured(1).toUpper();
            if (fn != QLatin1String("IF") && fn != QLatin1String("AND") && fn != QLatin1String("OR") && fn != QLatin1String("NOT") && !flux::formula::isKnownFunction(fn)) {
                known = false; break;
            }
        }
        if (!known) {
            QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("That formula uses a function Flux Office does not support. The cell was not changed."));
            return false;
        }
        cell = flux::xlsx::Cell();
        cell.styleId = old.styleId;
        cell.formula = formula;
        m_wb->dirty = true;
        m_wb->recalculate();
        cell = s.cell(r, c);
        if (cell.unsupported) {
            QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("That formula could not be calculated safely. The cell was not changed."));
            if (hadOld) s.cell(r, c) = old; else s.cells.remove(qMakePair(r, c));
            m_wb->recalculate();
            return false;
        }
    } else {
        cell = flux::xlsx::Cell();
        cell.styleId = old.styleId;
        bool ok = false;
        double d = text.trimmed().toDouble(&ok);
        if (ok && !text.trimmed().isEmpty()) { cell.kind = flux::xlsx::Cell::Number; cell.number = d; }
        else if (text.compare(QLatin1String("TRUE"), Qt::CaseInsensitive) == 0) { cell.kind = flux::xlsx::Cell::Bool; cell.boolean = true; }
        else if (text.compare(QLatin1String("FALSE"), Qt::CaseInsensitive) == 0) { cell.kind = flux::xlsx::Cell::Bool; cell.boolean = false; }
        else { cell.kind = flux::xlsx::Cell::Text; cell.text = text; }
        cell.dirty = true;
        m_wb->dirty = true;
        if (m_wb->hasAnyFormula()) m_wb->recalculate();
    }
    emit modified();
    loadSheet();
    return true;
}

} // namespace flux::ui
