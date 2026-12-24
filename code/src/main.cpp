// Flux Code - a light native code editor (Qt6 Widgets, no Electron, no Chromium).
#include "flux_theme.h"

#include <QAbstractItemView>
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QDockWidget>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QFileSystemModel>
#include <QFontDatabase>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMainWindow>
#include <QMenuBar>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QRegularExpression>
#include <QShortcut>
#include <QSplitter>
#include <QStatusBar>
#include <QTabWidget>
#include <QSyntaxHighlighter>
#include <QTextBlock>
#include <QTextCharFormat>
#include <QToolBar>
#include <QToolButton>
#include <QTreeView>
#include <QVBoxLayout>
#include <QWidget>
#include <QPainter>
#include <QKeyEvent>
#include <QTextStream>
#include <QTextDocument>
#include <QTextCursor>
#include <QTextEdit>
#include <QTextFormat>
#include <QFont>
#include <QColor>
#include <QVector>
#include <QPair>
#include <functional>
#include <cstdio>

static const QString kTools = QStringLiteral("/usr/local/bin/flux-code-tools");

// ── Syntax highlighter for common languages ────────────────────────────────
class Highlighter : public QSyntaxHighlighter {
public:
    explicit Highlighter(QTextDocument *doc) : QSyntaxHighlighter(doc) {}
    void setLanguage(const QString &ext)
    {
        m_rules.clear();
        QTextCharFormat keyword; keyword.setForeground(QColor(QStringLiteral("#8b7cf6"))); keyword.setFontWeight(QFont::Bold);
        QTextCharFormat string; string.setForeground(QColor(QStringLiteral("#6fd6a8")));
        QTextCharFormat comment; comment.setForeground(QColor(QStringLiteral("#6c7a89"))); comment.setFontItalic(true);
        QTextCharFormat number; number.setForeground(QColor(QStringLiteral("#f5b971")));
        QString kw = QStringLiteral("\\b(if|else|for|while|return|class|def|import|from|function|const|let|var|fn|pub|struct|enum|impl|match|int|void|bool|true|false|None|null|async|await|try|catch|throw|switch|case|break|continue|new|self|this|package|func|type|interface|go|defer|using|namespace|template|auto|public|private|protected|static|const|mut)\\b");
        if (ext == QLatin1String("md")) kw = QStringLiteral("^#{1,6}\\s.*$");
        addRule(kw, keyword);
        addRule(QStringLiteral("\"([^\"\\\\]|\\\\.)*\""), string);
        addRule(QStringLiteral("'([^'\\\\]|\\\\.)*'"), string);
        addRule(QStringLiteral("\\b[0-9]+(\\.[0-9]+)?\\b"), number);
        if (ext == QLatin1String("py") || ext == QLatin1String("sh")) addRule(QStringLiteral("#.*$"), comment);
        else if (ext == QLatin1String("md")) addRule(QStringLiteral("^#.*$"), keyword);
        else { addRule(QStringLiteral("//.*$"), comment); addRule(QStringLiteral("/\\*.*\\*/"), comment); }
        rehighlight();
    }
protected:
    void highlightBlock(const QString &text) override
    {
        for (const auto &r : m_rules) {
            auto it = r.first.globalMatch(text);
            while (it.hasNext()) { auto m = it.next(); setFormat(m.capturedStart(), m.capturedLength(), r.second); }
        }
    }
private:
    QVector<QPair<QRegularExpression, QTextCharFormat>> m_rules;
    void addRule(const QString &pattern, const QTextCharFormat &fmt)
    {
        m_rules.append({QRegularExpression(pattern), fmt});
    }
};

class LineNumberArea : public QWidget {
public:
    explicit LineNumberArea(QWidget *parent = nullptr) : QWidget(parent) {}
    std::function<void(QPaintEvent *)> paint;
    QSize sizeHint() const override { return QSize(60, 0); }
protected:
    void paintEvent(QPaintEvent *ev) override { if (paint) paint(ev); }
};

// ── Code editor with line numbers, auto-indent, bracket help ───────────────
class CodeEditor : public QPlainTextEdit {
public:
    CodeEditor(const QString &path, QWidget *parent = nullptr) : QPlainTextEdit(parent), m_path(path)
    {
        setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        setLineWrapMode(QPlainTextEdit::NoWrap);
        setTabStopDistance(4 * fontMetrics().horizontalAdvance(QLatin1Char(' ')));
        m_highlighter = new Highlighter(document());
        m_highlighter->setLanguage(QFileInfo(path).suffix().toLower());
        m_lineArea = new LineNumberArea(this);
        m_lineArea->paint = [this](QPaintEvent *ev) { lineAreaPaint(ev); };
        connect(this, &QPlainTextEdit::blockCountChanged, this, [this](int) { updateLineArea(); });
        connect(this, &QPlainTextEdit::updateRequest, this, [this](const QRect &r, int dy) {
            if (dy) m_lineArea->scroll(0, dy); else m_lineArea->update(0, r.y(), m_lineArea->width(), r.height());
        });
        connect(this, &QPlainTextEdit::cursorPositionChanged, this, [this] { highlightCurrentLine(); });
        updateLineArea();
        highlightCurrentLine();
    }
    QString path() const { return m_path; }
    int lineAreaWidth() const { return 12 + fontMetrics().horizontalAdvance(QLatin1Char('9')) * 5; }
    void lineAreaPaint(QPaintEvent *event)
    {
        QPainter p(m_lineArea);
        p.fillRect(event->rect(), QColor(QStringLiteral("#0c1220")));
        QTextBlock block = firstVisibleBlock();
        int number = block.blockNumber();
        int top = qRound(blockBoundingGeometry(block).translated(contentOffset()).top());
        int bottom = top + qRound(blockBoundingRect(block).height());
        p.setPen(QColor(QStringLiteral("#6c7a89")));
        while (block.isValid() && top <= event->rect().bottom()) {
            if (block.isVisible() && bottom >= event->rect().top())
                p.drawText(0, top, m_lineArea->width() - 4, fontMetrics().height(), Qt::AlignRight, QString::number(number + 1));
            block = block.next(); top = bottom; bottom = top + qRound(blockBoundingRect(block).height()); ++number;
        }
    }
    void toggleComment()
    {
        QTextCursor c = textCursor();
        const QString prefix = m_path.endsWith(QLatin1String(".py")) || m_path.endsWith(QLatin1String(".sh")) ? QStringLiteral("# ") : QStringLiteral("// ");
        c.beginEditBlock();
        c.movePosition(QTextCursor::StartOfBlock);
        c.insertText(prefix);
        c.endEditBlock();
    }
    void duplicateLine()
    {
        QTextCursor c = textCursor();
        const int pos = c.position();
        c.movePosition(QTextCursor::StartOfBlock);
        c.movePosition(QTextCursor::EndOfBlock, QTextCursor::KeepAnchor);
        const QString line = c.selectedText();
        c.movePosition(QTextCursor::EndOfBlock);
        c.insertText(QStringLiteral("\n") + line);
        c.setPosition(pos);
        setTextCursor(c);
    }
private:
    QString m_path;
    Highlighter *m_highlighter = nullptr;
    LineNumberArea *m_lineArea = nullptr;
    void updateLineArea() { setViewportMargins(lineAreaWidth(), 0, 0, 0); m_lineArea->setGeometry(QRect(width() - lineAreaWidth(), 0, lineAreaWidth(), height())); }
    void highlightCurrentLine()
    {
        QList<QTextEdit::ExtraSelection> extras;
        QTextEdit::ExtraSelection sel;
        sel.format.setBackground(QColor(QStringLiteral("#141d2e")));
        sel.format.setProperty(QTextFormat::FullWidthSelection, true);
        sel.cursor = textCursor();
        sel.cursor.clearSelection();
        extras.append(sel);
        setExtraSelections(extras);
    }
    void keyPressEvent(QKeyEvent *e) override
    {
        if (e->key() == Qt::Key_Return || e->key() == Qt::Key_Enter) {
            QTextCursor c = textCursor();
            const QString line = c.block().text();
            QString indent;
            for (QChar ch : line) { if (ch == QLatin1Char(' ') || ch == QLatin1Char('\t')) indent += ch; else break; }
            if (line.trimmed().endsWith(QLatin1Char(':')) || line.trimmed().endsWith(QLatin1Char('{'))) indent += QStringLiteral("    ");
            QPlainTextEdit::keyPressEvent(e);
            c.insertText(indent);
            return;
        }
        if (e->text() == QLatin1String("}") ) {
            QTextCursor c = textCursor();
            if (c.block().text().trimmed().isEmpty() && c.block().text().size() >= 4) {
                const int pos = c.position();
                c.movePosition(QTextCursor::StartOfBlock);
                c.movePosition(QTextCursor::Right, QTextCursor::KeepAnchor, 4);
                c.removeSelectedText();
                c.setPosition(pos - 4);
                setTextCursor(c);
            }
        }
        QPlainTextEdit::keyPressEvent(e);
    }
};

class MainWindow : public QMainWindow {
public:
    explicit MainWindow(const QString &startFolder)
    {
        setWindowTitle(QStringLiteral("Flux Code"));
        resize(1280, 800);
        m_folder = startFolder.isEmpty() ? QDir::homePath() : startFolder;

        auto *tb = addToolBar(QStringLiteral("Main"));
        tb->setMovable(false);
        auto act = [tb](const QString &text, const QString &tip) {
            auto *b = new QToolButton(tb);
            b->setText(text);
            b->setToolTip(tip);
            tb->addWidget(b);
            return b;
        };
        auto *openFolder = act(QStringLiteral("Folder"), QStringLiteral("Open folder (Ctrl+K Ctrl+O)"));
        auto *saveBtn = act(QStringLiteral("Save"), QStringLiteral("Save file (Ctrl+S)"));
        auto *splitBtn = act(QStringLiteral("Split"), QStringLiteral("Toggle split view"));
        auto *searchBtn = act(QStringLiteral("Search"), QStringLiteral("Search across files (Ctrl+Shift+F)"));
        auto *paletteBtn = act(QStringLiteral("Palette"), QStringLiteral("Command palette (Ctrl+Shift+P)"));
        auto *terminalBtn = act(QStringLiteral("Terminal"), QStringLiteral("Toggle integrated terminal (Ctrl+`)"));
        auto *extBtn = act(QStringLiteral("Extensions"), QStringLiteral("Extensions marketplace and language packs"));
        auto *copilotBtn = act(QStringLiteral("Copilot"), QStringLiteral("Sign in to GitHub Copilot with your GitHub account"));
        auto *aiBtn = act(QStringLiteral("Flux AI"), QStringLiteral("Ask Flux AI about this file"));
        m_status = new QLabel(QStringLiteral("Ready"));
        statusBar()->addWidget(m_status, 1);

        auto *root = new QSplitter(Qt::Horizontal, this);
        setCentralWidget(root);

        // Sidebar: Explorer, Search results, Extensions, Git, Problems
        m_side = new QTabWidget(root);
        m_side->setMinimumWidth(220);
        auto *explorer = new QWidget(m_side);
        auto *el = new QVBoxLayout(explorer);
        el->setContentsMargins(0, 0, 0, 0);
        m_fsModel = new QFileSystemModel(this);
        m_fsModel->setRootPath(m_folder);
        m_tree = new QTreeView(explorer);
        m_tree->setModel(m_fsModel);
        m_tree->setRootIndex(m_fsModel->index(m_folder));
        m_tree->hideColumn(1); m_tree->hideColumn(2); m_tree->hideColumn(3);
        el->addWidget(m_tree, 1);
        m_side->addTab(explorer, QStringLiteral("Explorer"));

        m_searchResults = new QListWidget(m_side);
        m_side->addTab(m_searchResults, QStringLiteral("Search"));

        m_extList = new QListWidget(m_side);
        auto *extPage = new QWidget(m_side);
        auto *extLay = new QVBoxLayout(extPage);
        extLay->addWidget(m_extList, 1);
        auto *extRow = new QHBoxLayout();
        auto *extInstall = new QPushButton(QStringLiteral("Install"), extPage);
        auto *extRemove = new QPushButton(QStringLiteral("Remove"), extPage);
        auto *langBtn = new QPushButton(QStringLiteral("Language packs"), extPage);
        extRow->addWidget(extInstall); extRow->addWidget(extRemove); extRow->addWidget(langBtn);
        extLay->addLayout(extRow);
        m_side->addTab(extPage, QStringLiteral("Extensions"));

        auto *gitPage = new QWidget(m_side);
        auto *gl = new QVBoxLayout(gitPage);
        m_gitOut = new QPlainTextEdit(gitPage);
        m_gitOut->setReadOnly(true);
        auto *gitRow = new QHBoxLayout();
        for (const QString &g : {QStringLiteral("Status"), QStringLiteral("Diff"), QStringLiteral("Branches"), QStringLiteral("Commit"), QStringLiteral("Push")}) {
            auto *b = new QPushButton(g, gitPage);
            gitRow->addWidget(b);
            connect(b, &QPushButton::clicked, this, [this, g] { gitAction(g); });
        }
        gl->addWidget(m_gitOut, 1); gl->addLayout(gitRow);
        m_side->addTab(gitPage, QStringLiteral("Git"));

        m_problems = new QListWidget(m_side);
        auto *probPage = new QWidget(m_side);
        auto *pl = new QVBoxLayout(probPage);
        auto *checkBtn = new QPushButton(QStringLiteral("Check current file"), probPage);
        pl->addWidget(checkBtn); pl->addWidget(m_problems, 1);
        connect(checkBtn, &QPushButton::clicked, this, [this] { checkCurrentFile(); });
        m_side->addTab(probPage, QStringLiteral("Problems"));

        // Editor area with split view
        m_editors = new QSplitter(Qt::Horizontal, root);
        m_tabs = new QTabWidget(m_editors);
        m_tabs->setTabsClosable(true);
        m_tabs->setMovable(true);
        m_tabs2 = new QTabWidget(m_editors);
        m_tabs2->setTabsClosable(true);
        m_tabs2->hide();
        m_editors->addWidget(m_tabs);
        m_editors->addWidget(m_tabs2);

        // Bottom panel: terminal output/input
        auto *centre = new QWidget;
        auto *cl = new QVBoxLayout(centre);
        cl->setContentsMargins(0, 0, 0, 0);
        cl->addWidget(m_editors, 3);
        m_terminal = new QWidget(centre);
        auto *tl = new QVBoxLayout(m_terminal);
        tl->setContentsMargins(0, 0, 0, 0);
        m_termOut = new QPlainTextEdit(m_terminal);
        m_termOut->setReadOnly(true);
        m_termOut->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        m_termIn = new QLineEdit(m_terminal);
        m_termIn->setPlaceholderText(QStringLiteral("Run a command in the folder (Enter)"));
        tl->addWidget(m_termOut, 1); tl->addWidget(m_termIn);
        cl->addWidget(m_terminal, 1);
        root->addWidget(m_side);
        root->addWidget(centre);
        root->setSizes({260, 1000});

        // Wiring
        connect(m_tree, &QTreeView::doubleClicked, this, [this](const QModelIndex &idx) {
            const QString p = m_fsModel->filePath(idx);
            if (QFileInfo(p).isFile()) openFile(p);
        });
        connect(openFolder, &QToolButton::clicked, this, [this] {
            const QString dir = QFileDialog::getExistingDirectory(this, QStringLiteral("Open folder"), m_folder);
            if (!dir.isEmpty()) setFolder(dir);
        });
        connect(saveBtn, &QToolButton::clicked, this, [this] { saveCurrent(); });
        connect(splitBtn, &QToolButton::clicked, this, [this] { toggleSplit(); });
        connect(searchBtn, &QToolButton::clicked, this, [this] { searchDialog(); });
        connect(paletteBtn, &QToolButton::clicked, this, [this] { commandPalette(); });
        connect(terminalBtn, &QToolButton::clicked, this, [this] { m_terminal->setVisible(!m_terminal->isVisible()); });
        connect(extBtn, &QToolButton::clicked, this, [this] { refreshExtensions(); m_side->setCurrentIndex(2); });
        connect(copilotBtn, &QToolButton::clicked, this, [this] { copilotDialog(); });
        connect(aiBtn, &QToolButton::clicked, this, [this] { aiAsk(); });
        connect(extInstall, &QPushButton::clicked, this, [this] { extAction(QStringLiteral("install")); });
        connect(extRemove, &QPushButton::clicked, this, [this] { extAction(QStringLiteral("remove")); });
        connect(langBtn, &QPushButton::clicked, this, [this] { languagesDialog(); });
        connect(m_tabs, &QTabWidget::tabCloseRequested, this, [this](int i) { closeTab(m_tabs, i); });
        connect(m_tabs2, &QTabWidget::tabCloseRequested, this, [this](int i) { closeTab(m_tabs2, i); });
        connect(m_termIn, &QLineEdit::returnPressed, this, [this] {
            const QString cmd = m_termIn->text();
            m_termIn->clear();
            m_termOut->appendPlainText(QStringLiteral("$ ") + cmd);
            QProcess p;
            p.setWorkingDirectory(m_folder);
            p.start(QStringLiteral("bash"), {QStringLiteral("-lc"), cmd});
            p.waitForFinished(60000);
            m_termOut->appendPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        });
        connect(m_searchResults, &QListWidget::itemDoubleClicked, this, [this](QListWidgetItem *it) {
            const QString file = it->data(Qt::UserRole).toString();
            const int line = it->data(Qt::UserRole + 1).toInt();
            openFile(file);
            if (CodeEditor *e = currentEditor()) {
                QTextCursor c(e->document()->findBlockByNumber(qMax(0, line - 1)));
                e->setTextCursor(c);
            }
        });
        // Quick open (Ctrl+P)
        auto *quick = new QShortcut(QKeySequence(QStringLiteral("Ctrl+P")), this);
        connect(quick, &QShortcut::activated, this, [this] { quickOpen(); });
        auto *saveSc = new QShortcut(QKeySequence::Save, this);
        connect(saveSc, &QShortcut::activated, this, [this] { saveCurrent(); });
        auto *findSc = new QShortcut(QKeySequence(QStringLiteral("Ctrl+F")), this);
        connect(findSc, &QShortcut::activated, this, [this] { findReplace(); });
        auto *termSc = new QShortcut(QKeySequence(QStringLiteral("Ctrl+`")), this);
        connect(termSc, &QShortcut::activated, this, [this] { m_terminal->setVisible(!m_terminal->isVisible()); });
        auto *sideSc = new QShortcut(QKeySequence(QStringLiteral("Ctrl+B")), this);
        connect(sideSc, &QShortcut::activated, this, [this] { m_side->setVisible(!m_side->isVisible()); });

        setFolder(m_folder);
        refreshExtensions();
    }

    void openFileFromCli(const QString &path) { openFile(path); }

private:
    QString m_folder;
    QFileSystemModel *m_fsModel = nullptr;
    QTreeView *m_tree = nullptr;
    QTabWidget *m_side = nullptr;
    QTabWidget *m_tabs = nullptr;
    QTabWidget *m_tabs2 = nullptr;
    QSplitter *m_editors = nullptr;
    QListWidget *m_searchResults = nullptr;
    QListWidget *m_problems = nullptr;
    QListWidget *m_extList = nullptr;
    QPlainTextEdit *m_gitOut = nullptr;
    QWidget *m_terminal = nullptr;
    QPlainTextEdit *m_termOut = nullptr;
    QLineEdit *m_termIn = nullptr;
    QLabel *m_status = nullptr;

    CodeEditor *currentEditor() const
    {
        QTabWidget *tw = m_tabs;
        if (m_tabs2->isVisible() && m_tabs2->currentWidget()) tw = m_tabs2;
        return dynamic_cast<CodeEditor *>(tw->currentWidget());
    }
    void setFolder(const QString &dir)
    {
        m_folder = dir;
        m_fsModel->setRootPath(dir);
        m_tree->setRootIndex(m_fsModel->index(dir));
        setWindowTitle(QStringLiteral("Flux Code - %1").arg(dir));
    }
    void openFile(const QString &path, QTabWidget *target = nullptr)
    {
        QTabWidget *tw = target ? target : m_tabs;
        if (!tw) tw = m_tabs;
        for (int i = 0; i < tw->count(); ++i) {
            auto *e = dynamic_cast<CodeEditor *>(tw->widget(i));
            if (e && e->path() == path) { tw->setCurrentIndex(i); return; }
        }
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly)) {
            QMessageBox::warning(this, QStringLiteral("Flux Code"), QStringLiteral("Could not open %1").arg(path));
            return;
        }
        auto *ed = new CodeEditor(path, tw);
        ed->setPlainText(QString::fromUtf8(f.readAll()));
        ed->document()->setModified(false);
        const int idx = tw->addTab(ed, QFileInfo(path).fileName());
        tw->setTabToolTip(idx, path);
        tw->setCurrentIndex(idx);
        m_status->setText(QStringLiteral("%1  UTF-8").arg(path));
    }
    void setTabTitle(QTabWidget *tw, int i)
    {
        auto *ed = dynamic_cast<CodeEditor *>(tw->widget(i));
        if (ed) tw->setTabText(i, (ed->document()->isModified() ? QStringLiteral("*") : QString()) + QFileInfo(ed->path()).fileName());
    }
    void closeTab(QTabWidget *tw, int i)
    {
        auto *ed = dynamic_cast<CodeEditor *>(tw->widget(i));
        if (ed && ed->document()->isModified()) {
            if (QMessageBox::question(this, QStringLiteral("Unsaved changes"),
                    QStringLiteral("Close %1 without saving?").arg(QFileInfo(ed->path()).fileName())) != QMessageBox::Yes) return;
        }
        tw->removeTab(i);
        if (ed) ed->deleteLater();
    }
    void saveCurrent()
    {
        CodeEditor *ed = currentEditor();
        if (!ed) return;
        QFile f(ed->path());
        if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            QMessageBox::warning(this, QStringLiteral("Flux Code"), QStringLiteral("Could not save %1").arg(ed->path()));
            return;
        }
        f.write(ed->toPlainText().toUtf8());
        f.close();
        ed->document()->setModified(false);
        for (QTabWidget *tw : {m_tabs, m_tabs2})
            for (int i = 0; i < tw->count(); ++i)
                if (tw->widget(i) == ed) setTabTitle(tw, i);
        m_status->setText(QStringLiteral("Saved %1").arg(ed->path()));
    }
    void toggleSplit()
    {
        const bool show = !m_tabs2->isVisible();
        m_tabs2->setVisible(show);
        if (show && m_tabs2->count() == 0) {
            if (CodeEditor *ed = currentEditor()) openFile(ed->path(), m_tabs2);
        }
    }
    void quickOpen()
    {
        QStringList files;
        QDir dir(m_folder);
        for (const QFileInfo &fi : dir.entryInfoList(QDir::Files)) files << fi.fileName();
        bool ok = false;
        const QString pick = QInputDialog::getItem(this, QStringLiteral("Quick open"), QStringLiteral("File:"), files, 0, true, &ok);
        if (ok && !pick.isEmpty()) openFile(dir.filePath(pick));
    }
    void findReplace()
    {
        CodeEditor *ed = currentEditor();
        if (!ed) return;
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Find and replace"));
        auto *lay = new QVBoxLayout(&dlg);
        auto *find = new QLineEdit(&dlg); find->setPlaceholderText(QStringLiteral("Find"));
        auto *repl = new QLineEdit(&dlg); repl->setPlaceholderText(QStringLiteral("Replace with"));
        auto *matchCase = new QCheckBox(QStringLiteral("Match case"), &dlg);
        auto *row = new QHBoxLayout();
        auto *next = new QPushButton(QStringLiteral("Find next"), &dlg);
        auto *all = new QPushButton(QStringLiteral("Replace all"), &dlg);
        row->addWidget(next); row->addWidget(all);
        lay->addWidget(find); lay->addWidget(repl); lay->addWidget(matchCase); lay->addLayout(row);
        connect(next, &QPushButton::clicked, &dlg, [ed, find, matchCase] {
            if (!ed->find(find->text(), matchCase->isChecked() ? QTextDocument::FindCaseSensitively : QTextDocument::FindFlags())) {
                QTextCursor c(ed->document()); c.movePosition(QTextCursor::Start); ed->setTextCursor(c);
                ed->find(find->text(), matchCase->isChecked() ? QTextDocument::FindCaseSensitively : QTextDocument::FindFlags());
            }
        });
        connect(all, &QPushButton::clicked, &dlg, [ed, find, repl, matchCase] {
            QString text = ed->toPlainText();
            const QString target = find->text();
            if (target.isEmpty()) return;
            text.replace(target, repl->text(), matchCase->isChecked() ? Qt::CaseSensitive : Qt::CaseInsensitive);
            ed->setPlainText(text);
        });
        dlg.exec();
    }
    void searchDialog()
    {
        bool ok = false;
        const QString query = QInputDialog::getText(this, QStringLiteral("Search across files"), QStringLiteral("Text or regex:"), QLineEdit::Normal, QString(), &ok);
        if (!ok || query.isEmpty()) return;
        m_searchResults->clear();
        QProcess p;
        p.start(kTools, {QStringLiteral("search"), m_folder, query});
        p.waitForFinished(20000);
        for (const QString &line : QString::fromUtf8(p.readAllStandardOutput()).split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const QString file = line.section(QLatin1Char(':'), 0, 0);
            const int ln = line.section(QLatin1Char(':'), 1, 1).toInt();
            auto *it = new QListWidgetItem(line, m_searchResults);
            it->setData(Qt::UserRole, QDir(m_folder).filePath(file));
            it->setData(Qt::UserRole + 1, ln);
        }
        m_side->setCurrentIndex(1);
    }
    void gitAction(const QString &what)
    {
        QStringList args;
        if (what == QLatin1String("Status")) args = {QStringLiteral("status"), QStringLiteral("-sb")};
        else if (what == QLatin1String("Diff")) args = {QStringLiteral("diff"), QStringLiteral("--stat")};
        else if (what == QLatin1String("Branches")) args = {QStringLiteral("branch"), QStringLiteral("-a")};
        else if (what == QLatin1String("Commit")) {
            bool ok = false;
            const QString msg = QInputDialog::getText(this, QStringLiteral("Git commit"), QStringLiteral("Commit message:"), QLineEdit::Normal, QString(), &ok);
            if (!ok || msg.trimmed().isEmpty()) return;
            QProcess add; add.setWorkingDirectory(m_folder); add.start(QStringLiteral("git"), {QStringLiteral("add"), QStringLiteral("-A")}); add.waitForFinished(10000);
            args = {QStringLiteral("commit"), QStringLiteral("-m"), msg};
        } else if (what == QLatin1String("Push")) args = {QStringLiteral("push")};
        QProcess p;
        p.setWorkingDirectory(m_folder);
        p.start(QStringLiteral("git"), args);
        p.waitForFinished(60000);
        m_gitOut->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
    }
    void checkCurrentFile()
    {
        CodeEditor *ed = currentEditor();
        if (!ed) return;
        m_problems->clear();
        QProcess p;
        p.start(kTools, {QStringLiteral("check"), ed->path()});
        p.waitForFinished(15000);
        const QString out = (QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError())).trimmed();
        for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) m_problems->addItem(line);
        m_side->setCurrentIndex(4);
    }
    void runHelper(const QStringList &args, const QString &title)
    {
        QProcess p;
        p.start(kTools, args);
        p.waitForFinished(30000);
        QDialog dlg(this);
        dlg.setWindowTitle(title);
        dlg.resize(720, 480);
        auto *lay = new QVBoxLayout(&dlg);
        auto *out = new QPlainTextEdit(&dlg);
        out->setReadOnly(true);
        out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        lay->addWidget(out, 1);
        auto *bb = new QDialogButtonBox(QDialogButtonBox::Close, &dlg);
        connect(bb, &QDialogButtonBox::rejected, &dlg, &QDialog::reject);
        lay->addWidget(bb);
        dlg.exec();
    }
    void refreshExtensions()
    {
        m_extList->clear();
        QProcess p;
        p.start(kTools, {QStringLiteral("extensions"), QStringLiteral("list")});
        p.waitForFinished(10000);
        for (const QString &line : QString::fromUtf8(p.readAllStandardOutput()).split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const QString id = line.section(QLatin1Char('\t'), 0, 0);
            auto *it = new QListWidgetItem(line, m_extList);
            it->setData(Qt::UserRole, id);
        }
    }
    void extAction(const QString &what)
    {
        QListWidgetItem *it = m_extList->currentItem();
        if (!it) return;
        QProcess p;
        p.start(kTools, {QStringLiteral("extensions"), what, it->data(Qt::UserRole).toString()});
        p.waitForFinished(15000);
        m_status->setText(QString::fromUtf8(p.readAllStandardOutput()).trimmed());
        refreshExtensions();
    }
    void languagesDialog()
    {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Language packs and LSP"));
        dlg.resize(680, 460);
        auto *lay = new QVBoxLayout(&dlg);
        auto *list = new QListWidget(&dlg);
        QProcess listP;
        listP.start(kTools, {QStringLiteral("languages"), QStringLiteral("list")});
        listP.waitForFinished(10000);
        for (const QString &line : QString::fromUtf8(listP.readAllStandardOutput()).split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const QString name = line.section(QLatin1Char('\t'), 0, 0);
            auto *it = new QListWidgetItem(line, list);
            it->setData(Qt::UserRole, name);
        }
        auto *install = new QPushButton(QStringLiteral("Install / enable pack"), &dlg);
        auto *out = new QPlainTextEdit(&dlg);
        out->setReadOnly(true);
        connect(install, &QPushButton::clicked, &dlg, [this, list, out] {
            QListWidgetItem *it = list->currentItem();
            if (!it) return;
            QProcess p;
            p.start(kTools, {QStringLiteral("languages"), QStringLiteral("install"), it->data(Qt::UserRole).toString()});
            p.waitForFinished(15000);
            out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        });
        lay->addWidget(list, 1); lay->addWidget(install); lay->addWidget(out, 1);
        dlg.exec();
    }
    void copilotDialog()
    {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("GitHub Copilot"));
        dlg.resize(600, 380);
        auto *lay = new QVBoxLayout(&dlg);
        auto *info = new QLabel(QStringLiteral("Sign in with your own GitHub account using the device sign-in flow.\nFlux Code never asks for your GitHub password; the token is kept in the system keyring."), &dlg);
        info->setWordWrap(true);
        auto *login = new QPushButton(QStringLiteral("Sign in to GitHub"), &dlg);
        auto *status = new QPushButton(QStringLiteral("Check status"), &dlg);
        auto *logout = new QPushButton(QStringLiteral("Sign out"), &dlg);
        auto *out = new QPlainTextEdit(&dlg);
        out->setReadOnly(true);
        connect(login, &QPushButton::clicked, &dlg, [this, out] {
            QProcess p;
            p.start(kTools, {QStringLiteral("copilot"), QStringLiteral("login"), QStringLiteral("--timeout"), QStringLiteral("10")});
            p.waitForFinished(660000);
            out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        });
        connect(status, &QPushButton::clicked, &dlg, [this, out] {
            QProcess p;
            p.start(kTools, {QStringLiteral("copilot"), QStringLiteral("status")});
            p.waitForFinished(10000);
            out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        });
        connect(logout, &QPushButton::clicked, &dlg, [this, out] {
            QProcess p;
            p.start(kTools, {QStringLiteral("copilot"), QStringLiteral("logout")});
            p.waitForFinished(10000);
            out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()));
        });
        lay->addWidget(info); lay->addWidget(login); lay->addWidget(status); lay->addWidget(logout); lay->addWidget(out, 1);
        dlg.exec();
    }
    void aiAsk()
    {
        CodeEditor *ed = currentEditor();
        const QString file = ed ? ed->path() : QString();
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Flux Code AI (local, OpenRouter or Freebuff)"));
        dlg.resize(700, 500);
        auto *lay = new QVBoxLayout(&dlg);
        auto *pick = new QComboBox(&dlg);
        pick->addItems({QStringLiteral("Explain"), QStringLiteral("Fix"), QStringLiteral("Write tests"), QStringLiteral("Complete inline")});
        auto *ask = new QLineEdit(&dlg);
        ask->setPlaceholderText(QStringLiteral("Extra instruction (optional)"));
        auto *run = new QPushButton(QStringLiteral("Ask"), &dlg);
        auto *out = new QPlainTextEdit(&dlg);
        out->setReadOnly(true);
        connect(run, &QPushButton::clicked, &dlg, [pick, ask, out, file] {
            QStringList args;
            if (pick->currentIndex() == 3) args = {QStringLiteral("copilot"), QStringLiteral("complete"), QStringLiteral("--file"), file};
            else {
                const QString mode = pick->currentIndex() == 0 ? QStringLiteral("explain") : pick->currentIndex() == 1 ? QStringLiteral("fix") : QStringLiteral("test");
                args = {QStringLiteral("ai"), mode, QStringLiteral("--file"), file};
                if (!ask->text().trimmed().isEmpty()) args << ask->text().trimmed();
            }
            QProcess p;
            p.start(kTools, args);
            p.waitForFinished(120000);
            out->setPlainText(QString::fromUtf8(p.readAllStandardOutput()) + QString::fromUtf8(p.readAllStandardError()));
        });
        lay->addWidget(pick); lay->addWidget(ask); lay->addWidget(run); lay->addWidget(out, 1);
        dlg.exec();
    }
    void commandPalette()
    {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Command palette"));
        dlg.resize(520, 360);
        auto *lay = new QVBoxLayout(&dlg);
        auto *filter = new QLineEdit(&dlg);
        filter->setPlaceholderText(QStringLiteral("Type a command..."));
        auto *list = new QListWidget(&dlg);
        const QStringList cmds = {QStringLiteral("Open folder"), QStringLiteral("Save file"), QStringLiteral("Find and replace"),
                                  QStringLiteral("Search across files"), QStringLiteral("Toggle split view"), QStringLiteral("Toggle terminal"),
                                  QStringLiteral("Toggle sidebar"), QStringLiteral("Extensions"), QStringLiteral("Language packs"),
                                  QStringLiteral("GitHub Copilot"), QStringLiteral("Flux AI chat"), QStringLiteral("Check file problems"),
                                  QStringLiteral("Git status"), QStringLiteral("Git commit"), QStringLiteral("Quick open")};
        list->addItems(cmds);
        connect(filter, &QLineEdit::textChanged, &dlg, [list, cmds](const QString &t) {
            list->clear();
            for (const QString &c : cmds) if (c.contains(t, Qt::CaseInsensitive)) list->addItem(c);
        });
        auto run = [this, &dlg](QListWidgetItem *it) {
            if (!it) return;
            const QString c = it->text();
            dlg.accept();
            if (c == QLatin1String("Save file")) saveCurrent();
            else if (c == QLatin1String("Find and replace")) findReplace();
            else if (c == QLatin1String("Search across files")) searchDialog();
            else if (c == QLatin1String("Toggle split view")) toggleSplit();
            else if (c == QLatin1String("Toggle terminal")) m_terminal->setVisible(!m_terminal->isVisible());
            else if (c == QLatin1String("Toggle sidebar")) m_side->setVisible(!m_side->isVisible());
            else if (c == QLatin1String("Extensions")) { refreshExtensions(); m_side->setCurrentIndex(2); }
            else if (c == QLatin1String("Language packs")) languagesDialog();
            else if (c == QLatin1String("GitHub Copilot")) copilotDialog();
            else if (c == QLatin1String("Flux AI chat")) aiAsk();
            else if (c == QLatin1String("Check file problems")) checkCurrentFile();
            else if (c == QLatin1String("Git status")) gitAction(QStringLiteral("Status"));
            else if (c == QLatin1String("Git commit")) gitAction(QStringLiteral("Commit"));
            else if (c == QLatin1String("Quick open")) quickOpen();
            else if (c == QLatin1String("Open folder")) {
                const QString dir = QFileDialog::getExistingDirectory(this, QStringLiteral("Open folder"), m_folder);
                if (!dir.isEmpty()) setFolder(dir);
            }
        };
        connect(list, &QListWidget::itemActivated, &dlg, run);
        connect(filter, &QLineEdit::returnPressed, &dlg, [list, run] { run(list->currentItem()); });
        lay->addWidget(filter); lay->addWidget(list, 1);
        dlg.exec();
    }
};

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-code"));
    QCoreApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    app.setDesktopFileName(QStringLiteral("flux-code"));
    flux::theme::apply(app, QStringLiteral("code"));

    const QStringList args = QCoreApplication::arguments();
    QString start = QDir::currentPath();
    QString file;
    for (int i = 1; i < args.size(); ++i) {
        if (args.at(i) == QStringLiteral("--help")) {
            QTextStream(stdout) << "Usage: flux-code [folder-or-file]\n";
            return 0;
        }
        if (args.at(i).startsWith(QLatin1Char('-'))) continue;
        const QFileInfo fi(args.at(i));
        if (fi.isDir()) start = fi.absoluteFilePath();
        else if (fi.isFile()) { start = fi.absolutePath(); file = fi.absoluteFilePath(); }
    }
    MainWindow w(start);
    w.show();
    if (!file.isEmpty()) w.openFileFromCli(file);
    return app.exec();
}
