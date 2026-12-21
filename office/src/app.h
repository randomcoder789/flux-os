#pragma once
#include "docx/model.h"
#include "pptx/model.h"
#include "xlsx/model.h"
#include <QMainWindow>
#include <QCloseEvent>
#include <QScrollArea>
#include <QStackedWidget>
#include <QTimer>
#include <QWidget>

class QStackedWidget;
class QTimer;
class QScrollArea;

namespace flux::ui {
class ModeBar;
class WarningBar;
class DocView;
class SheetView;
class SlideView;
}

namespace flux {

class AppWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit AppWindow(QWidget *parent = nullptr);
    ~AppWindow() override;
    bool openFile(const QString &path);
protected:
    void closeEvent(QCloseEvent *event) override;
private:
    enum Mode { DocMode = 0, SheetMode = 1, SlideMode = 2 };
    Mode m_mode = DocMode;
    flux::docx::DocModel m_doc;
    flux::xlsx::Workbook m_wb;
    flux::pptx::Deck m_deck;
    QString m_path;
    bool m_loading = false;

    flux::ui::ModeBar *m_modeBar = nullptr;
    flux::ui::WarningBar *m_warning = nullptr;
    QStackedWidget *m_stack = nullptr;
    flux::ui::DocView *m_docView = nullptr;
    flux::ui::SheetView *m_sheetView = nullptr;
    flux::ui::SlideView *m_slideView = nullptr;

    void setMode(Mode mode);
    void newModel(Mode mode);
    void showCurrent();
    void showWarnings(bool readOnly, const QStringList &warnings);
    bool maybeSave();
    bool save();
    bool saveAs();
    bool isDirty() const;
    QWidget *currentView() const;
    // Writes opt-in AI panel context: file, mode, warnings and a text excerpt.
    void writeContext();
    QTimer *m_contextTimer = nullptr;
};

} // namespace flux
