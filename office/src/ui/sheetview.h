#pragma once
#include "xlsx/model.h"
#include <QWidget>
#include <QComboBox>
#include <QLabel>
#include <QLineEdit>
#include <QTableWidget>

class QTableWidget;
class QLineEdit;
class QComboBox;
class QLabel;

namespace flux::ui {

class SheetView : public QWidget {
    Q_OBJECT
public:
    explicit SheetView(QWidget *parent = nullptr);
    void setModel(flux::xlsx::Workbook *wb);
    void setReadOnly(bool readOnly);
    void reload();
    int currentSheet() const;
    flux::xlsx::Workbook *workbook() const { return m_wb; }
signals:
    void modified();
    void warning(const QString &text);
private:
    flux::xlsx::Workbook *m_wb = nullptr;
    QTableWidget *m_table = nullptr;
    QLineEdit *m_formula = nullptr;
    QComboBox *m_sheets = nullptr;
    QLabel *m_cellLabel = nullptr;
    bool m_loading = false;
    bool m_readOnly = false;
    int m_sheetIndex = 0;
    int m_rows = 40;
    int m_cols = 16;
    flux::xlsx::Cell *currentCell();
    void loadSheet();
    void updateFormulaBar();
    bool commitCurrent(const QString &input);
};

} // namespace flux::ui
