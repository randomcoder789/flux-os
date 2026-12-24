#include "app.h"
#include "ui/docview.h"
#include "ui/modebar.h"
#include "ui/sheetview.h"
#include "ui/slideshow.h"
#include "ui/slideview.h"
#include "ui/warningbar.h"
#include "toolspanel.h"
#include <QCloseEvent>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMessageBox>
#include <QScrollArea>
#include <QStackedWidget>
#include <QTimer>
#include <QVBoxLayout>
#include <QWidget>
#include <QDialog>
#include <QHBoxLayout>
#include <QPushButton>
#include <QProcess>
#include <QPlainTextEdit>
#include <QFileDevice>
#include <QIODevice>
#include <QString>
#include <QStringList>

namespace flux {

AppWindow::AppWindow(QWidget *parent) : QMainWindow(parent)
{
    setWindowTitle(QStringLiteral("Flux Office"));
    resize(1024, 720);
    setMinimumSize(720, 480);

    auto *central = new QWidget(this);
    auto *lay = new QVBoxLayout(central);
    lay->setContentsMargins(0, 0, 0, 0);
    lay->setSpacing(0);
    m_modeBar = new flux::ui::ModeBar(central);
    lay->addWidget(m_modeBar);
    m_warning = new flux::ui::WarningBar(central);
    lay->addWidget(m_warning);

    m_stack = new QStackedWidget(central);
    m_docView = new flux::ui::DocView(m_stack);
    auto *docScroll = new QScrollArea(m_stack);
    docScroll->setWidget(m_docView);
    docScroll->setWidgetResizable(false);
    docScroll->setAlignment(Qt::AlignHCenter | Qt::AlignTop);
    m_sheetView = new flux::ui::SheetView(m_stack);
    m_slideView = new flux::ui::SlideView(m_stack);
    m_stack->addWidget(docScroll);
    m_stack->addWidget(m_sheetView);
    m_stack->addWidget(m_slideView);
    lay->addWidget(m_stack, 1);
    auto *toolRow = new QHBoxLayout();
    auto *toolsButton = new QPushButton(QStringLiteral("Flux Tools"), central);
    auto *presenterButton = new QPushButton(QStringLiteral("Presenter mode"), central);
    toolRow->addStretch(1);
    toolRow->addWidget(presenterButton);
    toolRow->addWidget(toolsButton);
    lay->addLayout(toolRow);
    setCentralWidget(central);

    connect(toolsButton, &QPushButton::clicked, this, [this] {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Flux Office tools"));
        dlg.resize(800, 640);
        auto *dl = new QVBoxLayout(&dlg);
        QVector<flux::tools::Entry> entries = {
            {QStringLiteral("1. Templates gallery"), {QStringLiteral("templates"), QStringLiteral("list")}, QStringLiteral("Make: templates essay --out essay.docx | report | invoice | letter | resume | timetable | budget | planner")},
            {QStringLiteral("2. Track changes and comments"), {QStringLiteral("track"), QStringLiteral("list")}, QStringLiteral("add --file F --text \"change\" | accept --id 1 | reject --id 1 | comment-add --file F --text \"note\"")},
            {QStringLiteral("3. Local style coach"), {QStringLiteral("style")}, QStringLiteral("Extra: file path (offline spelling, grammar, passive voice, long sentences)")},
            {QStringLiteral("4. Citations and bibliography"), {QStringLiteral("cite"), QStringLiteral("list")}, QStringLiteral("Add: cite add --title T --author A --year 2026 --url U ; list --style apa|mla|harvard")},
            {QStringLiteral("5. Equation editor"), {QStringLiteral("equation")}, QStringLiteral("Extra: expression text (preview and numbered list)")},
            {QStringLiteral("7. Document compare"), {QStringLiteral("compare")}, QStringLiteral("Extra: old.docx new.docx [--html --out diff.html]")},
            {QStringLiteral("8. Read aloud"), {QStringLiteral("read-aloud")}, QStringLiteral("Extra: file path --voice en")},
            {QStringLiteral("9. AI outline writer"), {QStringLiteral("ai"), QStringLiteral("outline")}, QStringLiteral("Extra: --title \"My essay\" --text \"title and length\"")},
            {QStringLiteral("10. Summarise and rewrite"), {QStringLiteral("ai"), QStringLiteral("rewrite")}, QStringLiteral("Extra: --file F --style-mode simplify|formal|casual|translate")},
            {QStringLiteral("11. Quiz and flashcards from notes"), {QStringLiteral("ai"), QStringLiteral("quiz")}, QStringLiteral("Extra: --file notes.txt (or mode flashcards)")},
            {QStringLiteral("12. Report from spreadsheet"), {QStringLiteral("ai"), QStringLiteral("report")}, QStringLiteral("Extra: --file budget.csv --out report.txt")},
            {QStringLiteral("19. Presenter mode"), {QStringLiteral("presenter"), QStringLiteral("status")}, QStringLiteral("next | prev | start --total 10 --notes \"n1|n2\" (phone remote over Flux Link)")},
            {QStringLiteral("20. Layout themes"), {QStringLiteral("layout")}, QStringLiteral("Extra: midnight-blue | forest-night | ocean-deep | monochrome | nord-frost | terminal-green")},
            {QStringLiteral("21. Speaker notes generator"), {QStringLiteral("ai"), QStringLiteral("speaker-notes")}, QStringLiteral("Extra: --file slides.pptx --out notes.txt")},
            {QStringLiteral("22. Export to PDF and images"), {QStringLiteral("export")}, QStringLiteral("Extra: file.pptx --format pdf|images --out out")},
            {QStringLiteral("23. PDF editor"), {QStringLiteral("pdf"), QStringLiteral("merge")}, QStringLiteral("merge --out m.pdf a.pdf b.pdf | split a.pdf --out dir | rotate a.pdf --out r.pdf | text a.pdf")},
            {QStringLiteral("24. Fill and sign forms"), {QStringLiteral("pdf"), QStringLiteral("fill")}, QStringLiteral("Extra: form.pdf --values Name=Matt --out filled.pdf ; sign --image sig.png")},
            {QStringLiteral("25. Scan to text (OCR)"), {QStringLiteral("ocr")}, QStringLiteral("Extra: photo.png --out text.txt (offline tesseract)")},
            {QStringLiteral("28. Reference panel"), {QStringLiteral("refs"), QStringLiteral("list")}, QStringLiteral("note --text \"...\" | source --text \"Title\" --url https://...")},
            {QStringLiteral("29. Word count and reading time"), {QStringLiteral("wordcount")}, QStringLiteral("Extra: file path")},
            {QStringLiteral("30. Distraction-free writing mode"), {QStringLiteral("wordcount")}, QStringLiteral("Use full-window writing in Flux Office (one page, one font)")},
            {QStringLiteral("31. Mind map and diagram"), {QStringLiteral("mindmap")}, QStringLiteral("Extra: file.docx --format mermaid|json --out map.mmd")},
            {QStringLiteral("32. Quick document search"), {QStringLiteral("search")}, QStringLiteral("Extra: folder query")},
            {QStringLiteral("34. Share sheet"), {QStringLiteral("share")}, QStringLiteral("Extra: file link|email|files")},
        };
        auto *panel = new flux::tools::Panel(QStringLiteral("/usr/local/bin/flux-office-tools"), entries, &dlg);
        if (!m_path.isEmpty()) panel->setExtra(m_path);
        dl->addWidget(panel, 1);
        dlg.exec();
    });
    connect(presenterButton, &QPushButton::clicked, this, [this] {
        QProcess::startDetached(QStringLiteral("/usr/local/bin/flux-office-tools"),
                               {QStringLiteral("presenter"), QStringLiteral("start"),
                                QStringLiteral("--total"), QString::number(m_deck.slides.size())});
    });

    connect(m_modeBar, &flux::ui::ModeBar::modeChosen, this, [this](int mode) {
        if (mode == int(m_mode)) return;
        setMode(Mode(mode));
    });
    connect(m_modeBar, &flux::ui::ModeBar::newChosen, this, [this](int mode) {
        if (!maybeSave()) return;
        newModel(Mode(mode));
    });
    connect(m_modeBar, &flux::ui::ModeBar::openChosen, this, [this] {
        if (!maybeSave()) return;
        QString filter = QStringLiteral("Office files (*.docx *.xlsx *.pptx);;Documents (*.docx);;Spreadsheets (*.xlsx);;Presentations (*.pptx)");
        QString path = QFileDialog::getOpenFileName(this, QStringLiteral("Open in Flux Office"), QString(), filter);
        if (!path.isEmpty()) openFile(path);
    });
    connect(m_modeBar, &flux::ui::ModeBar::saveChosen, this, [this] { save(); });
    connect(m_modeBar, &flux::ui::ModeBar::saveAsChosen, this, [this] { saveAs(); });
    connect(m_modeBar, &flux::ui::ModeBar::slideshowChosen, this, [this] {
        if (m_mode != SlideMode || m_deck.readOnly) return;
        auto *show = new flux::ui::Slideshow(this);
        show->setAttribute(Qt::WA_DeleteOnClose);
        show->start(&m_deck, m_slideView->currentSlide());
    });
    connect(m_docView, &flux::ui::DocView::modified, this, [this] { setWindowModified(true); });
    connect(m_sheetView, &flux::ui::SheetView::modified, this, [this] { setWindowModified(true); });
    connect(m_sheetView, &flux::ui::SheetView::warning, this, [this](const QString &text) { m_warning->showWarning(text); });
    connect(m_slideView, &flux::ui::SlideView::modified, this, [this] { setWindowModified(true); });
    connect(m_slideView, &flux::ui::SlideView::slideshowRequested, this, [this](int from) {
        if (m_deck.readOnly) return;
        auto *show = new flux::ui::Slideshow(this);
        show->setAttribute(Qt::WA_DeleteOnClose);
        show->start(&m_deck, from);
    });

    newModel(DocMode);

    m_contextTimer = new QTimer(this);
    m_contextTimer->setInterval(2000);
    connect(m_contextTimer, &QTimer::timeout, this, &AppWindow::writeContext);
    m_contextTimer->start();
}

AppWindow::~AppWindow()
{
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (!runtime.isEmpty()) {
        QFile::remove(QDir(runtime).filePath(QStringLiteral("flux/ai/context/%1.json")
                                             .arg(QCoreApplication::applicationPid())));
    }
}

void AppWindow::writeContext()
{
    if (!isActiveWindow()) return;
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runtime.isEmpty()) return;
    const QString dir = QDir(runtime).filePath(QStringLiteral("flux/ai/context"));
    if (!QDir().mkpath(dir)) return;

    QString mode = m_mode == DocMode ? QStringLiteral("document")
                   : m_mode == SheetMode ? QStringLiteral("spreadsheet")
                                         : QStringLiteral("presentation");
    bool readOnly = m_mode == DocMode ? m_doc.readOnly : m_mode == SheetMode ? m_wb.readOnly : m_deck.readOnly;
    const QStringList warnings = m_mode == DocMode ? m_doc.warnings : m_mode == SheetMode ? m_wb.warnings : m_deck.warnings;

    QString text;
    if (m_mode == DocMode) {
        for (const auto &block : m_doc.blocks) {
            if (block.kind == flux::docx::Block::Para) {
                QString line;
                for (const auto &run : block.para.runs) line += run.text;
                text += line + QLatin1Char('\n');
            } else {
                for (const auto &row : block.table.rows) text += row.join(QStringLiteral(" | ")) + QLatin1Char('\n');
            }
            if (text.size() > 16384) break;
        }
    } else if (m_mode == SheetMode) {
        for (const auto &sheet : m_wb.sheets) {
            text += QStringLiteral("Sheet: %1\n").arg(sheet.name);
            const int maxR = qMin(sheet.maxRow(), 40);
            const int maxC = qMin(sheet.maxCol(), 20);
            for (int r = 0; r <= maxR; ++r) {
                QStringList cells;
                for (int c = 0; c <= maxC; ++c) {
                    const auto *cell = sheet.find(r, c);
                    if (cell) cells << cell->display();
                    else cells << QString();
                }
                text += cells.join(QLatin1Char('\t')) + QLatin1Char('\n');
            }
            if (text.size() > 16384) break;
        }
    } else {
        for (int i = 0; i < m_deck.slides.size(); ++i) {
            text += QStringLiteral("Slide %1\n").arg(i + 1);
            for (const auto &shape : m_deck.slides.at(i).shapes) {
                if (!shape.text.isEmpty()) text += shape.text + QLatin1Char('\n');
            }
            if (text.size() > 16384) break;
        }
    }
    if (text.size() > 16384) text = text.left(16384) + QStringLiteral("\n[cut]");

    QJsonObject ctx;
    ctx.insert(QStringLiteral("app"), QStringLiteral("flux-office"));
    ctx.insert(QStringLiteral("pid"), static_cast<qint64>(QCoreApplication::applicationPid()));
    ctx.insert(QStringLiteral("private"), false);
    ctx.insert(QStringLiteral("path"), m_path);
    ctx.insert(QStringLiteral("mode"), mode);
    ctx.insert(QStringLiteral("read_only"), readOnly);
    ctx.insert(QStringLiteral("warnings"), warnings.join(QStringLiteral("; ")));
    ctx.insert(QStringLiteral("selection"), QString());
    ctx.insert(QStringLiteral("text"), text);
    QFile out(QDir(dir).filePath(QString::number(QCoreApplication::applicationPid()) + QStringLiteral(".json")));
    if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        out.write(QJsonDocument(ctx).toJson(QJsonDocument::Compact));
        out.close();
    }
}

bool AppWindow::isDirty() const
{
    if (m_mode == DocMode) return m_doc.dirty;
    if (m_mode == SheetMode) return m_wb.dirty;
    return m_deck.dirty;
}

QWidget *AppWindow::currentView() const
{
    if (m_mode == DocMode) return m_stack->widget(0);
    if (m_mode == SheetMode) return m_stack->widget(1);
    return m_stack->widget(2);
}

void AppWindow::showWarnings(bool readOnly, const QStringList &warnings)
{
    if (readOnly) {
        QString msg = QStringLiteral("Read-only: this file uses features Flux Office cannot safely edit. It will not be changed.");
        if (!warnings.isEmpty()) msg += QStringLiteral(" Details: ") + warnings.join(QStringLiteral("; "));
        m_warning->showWarning(msg);
    } else if (!warnings.isEmpty()) {
        m_warning->showWarning(warnings.join(QStringLiteral("; ")));
    } else {
        m_warning->clearMessage();
    }
}

void AppWindow::setMode(Mode mode)
{
    m_mode = mode;
    m_modeBar->setMode(int(mode));
    m_stack->setCurrentIndex(int(mode));
}

void AppWindow::newModel(Mode mode)
{
    m_path.clear();
    m_loading = true;
    if (mode == DocMode) {
        m_doc = flux::docx::newDocx();
        m_docView->setModel(&m_doc);
        m_docView->setReadOnly(false);
    } else if (mode == SheetMode) {
        m_wb = flux::xlsx::newXlsx();
        m_sheetView->setModel(&m_wb);
        m_sheetView->setReadOnly(false);
    } else {
        m_deck = flux::pptx::newPptx();
        m_slideView->setDeck(&m_deck);
        m_slideView->setReadOnly(false);
    }
    m_loading = false;
    m_warning->clearMessage();
    setMode(mode);
    showCurrent();
    setWindowTitle(QStringLiteral("Untitled - Flux Office[*]"));
    setWindowModified(true);
}

bool AppWindow::openFile(const QString &path)
{
    QFileInfo fi(path);
    if (!fi.exists() || !fi.isFile()) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("That file does not exist:\n") + path);
        return false;
    }
    QString suffix = fi.suffix().toLower();
    if (suffix != QLatin1String("docx") && suffix != QLatin1String("xlsx") && suffix != QLatin1String("pptx")) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"),
                             QStringLiteral("Flux Office opens .docx, .xlsx and .pptx files only. The file was not changed.\n\nOld binary formats (.doc, .xls, .ppt) and macro-enabled files are not supported."));
        return false;
    }
    m_loading = true;
    bool ok = false;
    QStringList warnings;
    bool readOnly = false;
    if (suffix == QLatin1String("docx")) {
        flux::docx::DocModel model;
        ok = flux::docx::readDocx(path, model);
        if (!ok) {
            m_loading = false;
            QMessageBox::warning(this, QStringLiteral("Flux Office"), model.error.isEmpty() ? QStringLiteral("Cannot open this document.") : model.error);
            return false;
        }
        m_doc = model;
        readOnly = m_doc.readOnly;
        warnings = m_doc.warnings;
        m_docView->setModel(&m_doc);
        m_docView->setReadOnly(readOnly);
        setMode(DocMode);
    } else if (suffix == QLatin1String("xlsx")) {
        flux::xlsx::Workbook wb;
        ok = flux::xlsx::readXlsx(path, wb);
        if (!ok) {
            m_loading = false;
            QMessageBox::warning(this, QStringLiteral("Flux Office"), wb.error.isEmpty() ? QStringLiteral("Cannot open this spreadsheet.") : wb.error);
            return false;
        }
        m_wb = wb;
        readOnly = m_wb.readOnly;
        warnings = m_wb.warnings;
        m_sheetView->setModel(&m_wb);
        m_sheetView->setReadOnly(readOnly);
        setMode(SheetMode);
    } else {
        flux::pptx::Deck deck;
        ok = flux::pptx::readPptx(path, deck);
        if (!ok) {
            m_loading = false;
            QMessageBox::warning(this, QStringLiteral("Flux Office"), deck.error.isEmpty() ? QStringLiteral("Cannot open this presentation.") : deck.error);
            return false;
        }
        m_deck = deck;
        readOnly = m_deck.readOnly;
        warnings = m_deck.warnings;
        m_slideView->setDeck(&m_deck);
        m_slideView->setReadOnly(readOnly);
        setMode(SlideMode);
    }
    m_loading = false;
    m_path = fi.absoluteFilePath();
    showWarnings(readOnly, warnings);
    showCurrent();
    setWindowTitle(fi.fileName() + QStringLiteral(" - Flux Office[*]") + (readOnly ? QStringLiteral(" (read-only)") : QString()));
    setWindowModified(false);
    writeContext();
    return true;
}

void AppWindow::showCurrent()
{
    m_modeBar->setMode(int(m_mode));
    m_stack->setCurrentIndex(int(m_mode));
    if (m_mode == DocMode) m_docView->reload();
    else if (m_mode == SheetMode) m_sheetView->reload();
    else m_slideView->reload();
}

bool AppWindow::maybeSave()
{
    if (!isDirty()) return true;
    auto btn = QMessageBox::question(this, QStringLiteral("Flux Office"), QStringLiteral("Save changes before closing this file?"),
                                     QMessageBox::Save | QMessageBox::Discard | QMessageBox::Cancel, QMessageBox::Save);
    if (btn == QMessageBox::Cancel) return false;
    if (btn == QMessageBox::Discard) return true;
    return save();
}

bool AppWindow::saveAs()
{
    if (m_mode == DocMode && m_doc.readOnly) { QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("This file is open read-only and cannot be saved.")); return false; }
    if (m_mode == SheetMode && m_wb.readOnly) { QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("This file is open read-only and cannot be saved.")); return false; }
    if (m_mode == SlideMode && m_deck.readOnly) { QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("This file is open read-only and cannot be saved.")); return false; }
    QString ext = m_mode == DocMode ? QStringLiteral("docx") : m_mode == SheetMode ? QStringLiteral("xlsx") : QStringLiteral("pptx");
    QString filter = m_mode == DocMode ? QStringLiteral("Word document (*.docx)") : m_mode == SheetMode ? QStringLiteral("Excel workbook (*.xlsx)") : QStringLiteral("PowerPoint presentation (*.pptx)");
    QString start = m_path.isEmpty() ? QStringLiteral("Untitled.") + ext : m_path;
    QString path = QFileDialog::getSaveFileName(this, QStringLiteral("Save As"), start, filter);
    if (path.isEmpty()) return false;
    if (QFileInfo(path).suffix().isEmpty()) path += QLatin1Char('.') + ext;
    if (QFileInfo(path).suffix().toLower() != ext) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("Flux Office saves only .%1 files in this mode. Choose a .%1 file name.").arg(ext));
        return false;
    }
    QString err;
    bool ok = false;
    if (m_mode == DocMode) ok = flux::docx::writeDocx(path, m_doc, &err);
    else if (m_mode == SheetMode) { m_wb.recalculate(); ok = flux::xlsx::writeXlsx(path, m_wb, &err); }
    else ok = flux::pptx::writePptx(path, m_deck, &err);
    if (!ok) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("The file was not saved: ") + err + QStringLiteral("\nThe original file was not changed."));
        return false;
    }
    if (m_mode == DocMode) { showWarnings(m_doc.readOnly, m_doc.warnings); m_docView->setModel(&m_doc); }
    else if (m_mode == SheetMode) { showWarnings(m_wb.readOnly, m_wb.warnings); m_sheetView->setModel(&m_wb); }
    else { showWarnings(m_deck.readOnly, m_deck.warnings); m_slideView->setDeck(&m_deck); }
    m_path = path;
    setWindowModified(false);
    setWindowTitle(QFileInfo(path).fileName() + QStringLiteral(" - Flux Office[*]"));
    writeContext();
    return true;
}

bool AppWindow::save()
{
    if (m_path.isEmpty()) return saveAs();
    if ((m_mode == DocMode && m_doc.readOnly) || (m_mode == SheetMode && m_wb.readOnly) || (m_mode == SlideMode && m_deck.readOnly)) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("This file is open read-only and cannot be saved. The original file stays unchanged."));
        return false;
    }
    QString err;
    bool ok = false;
    if (m_mode == DocMode) ok = flux::docx::writeDocx(m_path, m_doc, &err);
    else if (m_mode == SheetMode) { m_wb.recalculate(); ok = flux::xlsx::writeXlsx(m_path, m_wb, &err); }
    else ok = flux::pptx::writePptx(m_path, m_deck, &err);
    if (!ok) {
        QMessageBox::warning(this, QStringLiteral("Flux Office"), QStringLiteral("The file was not saved: ") + err + QStringLiteral("\nThe original file was not changed."));
        return false;
    }
    setWindowModified(false);
    return true;
}

void AppWindow::closeEvent(QCloseEvent *event)
{
    if (!maybeSave()) { event->ignore(); return; }
    event->accept();
}

} // namespace flux
