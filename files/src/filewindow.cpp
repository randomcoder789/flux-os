#include "filewindow.h"
#include "toolspanel.h"

#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPushButton>
#include <QStandardPaths>
#include <QUrl>
#include <QVBoxLayout>
#include <QWidget>
#include <QDialog>
#include <QPlainTextEdit>
#include <QSplitter>
#include <QProcess>
#include <QJsonDocument>
#include <QJsonObject>
#include <QAbstractItemView>
#include <QByteArray>
#include <QCoreApplication>
#include <QFileDevice>
#include <QIODevice>
#include <QListWidgetItem>

static QString cleanFolder(const QString &path)
{
    const QFileInfo fi(path);
    if (fi.isDir()) return QDir(path).absolutePath();
    if (fi.isFile()) return fi.absolutePath();
    return QDir::homePath();
}

FileWindow::FileWindow(const QString &startPath, QWidget *parent)
    : QMainWindow(parent)
{
    setWindowTitle(QStringLiteral("Flux Files"));
    resize(900, 620);
    // Colours come from the shared Flux theme (flux::theme::apply).


    auto *central = new QWidget(this);
    auto *layout = new QVBoxLayout(central);
    layout->setContentsMargins(12, 12, 12, 12);
    layout->setSpacing(10);

    auto *nav = new QHBoxLayout();
    auto *up = new QPushButton(QStringLiteral("Up"), central);
    auto *home = new QPushButton(QStringLiteral("Home"), central);
    auto *open = new QPushButton(QStringLiteral("Open"), central);
    auto *folder = new QPushButton(QStringLiteral("New folder"), central);
    auto *rename = new QPushButton(QStringLiteral("Rename"), central);
    auto *trash = new QPushButton(QStringLiteral("Move to trash"), central);
    m_path = new QLineEdit(central);
    m_path->setPlaceholderText(QStringLiteral("Path"));
    nav->addWidget(up);
    nav->addWidget(home);
    nav->addWidget(m_path, 1);
    nav->addWidget(open);
    layout->addLayout(nav);

    auto *toolsButton = new QPushButton(QStringLiteral("Flux Tools"), central);
    nav->addWidget(toolsButton);
    auto *split = new QSplitter(Qt::Horizontal, central);
    m_list = new QListWidget(split);
    m_list->setSelectionMode(QAbstractItemView::SingleSelection);
    m_preview = new QPlainTextEdit(split);
    m_preview->setReadOnly(true);
    m_preview->setPlaceholderText(QStringLiteral("Quick preview"));
    split->addWidget(m_list);
    split->addWidget(m_preview);
    split->setSizes({560, 320});
    layout->addWidget(split, 1);

    auto *actions = new QHBoxLayout();
    actions->addWidget(folder);
    actions->addWidget(rename);
    actions->addWidget(trash);
    actions->addStretch(1);
    m_status = new QLabel(central);
    actions->addWidget(m_status);
    layout->addLayout(actions);
    setCentralWidget(central);

    connect(up, &QPushButton::clicked, this, &FileWindow::goUp);
    connect(home, &QPushButton::clicked, this, &FileWindow::goHome);
    connect(open, &QPushButton::clicked, this, &FileWindow::openSelected);
    connect(folder, &QPushButton::clicked, this, &FileWindow::newFolder);
    connect(rename, &QPushButton::clicked, this, &FileWindow::renameSelected);
    connect(trash, &QPushButton::clicked, this, &FileWindow::trashSelected);
    connect(m_list, &QListWidget::itemDoubleClicked, this, [this](QListWidgetItem *) { openSelected(); });
    connect(m_list, &QListWidget::itemSelectionChanged, this, &FileWindow::selectionChanged);
    connect(m_path, &QLineEdit::returnPressed, this, &FileWindow::pathEntered);
    connect(toolsButton, &QPushButton::clicked, this, [this] {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Flux Files tools"));
        dlg.resize(780, 620);
        auto *lay = new QVBoxLayout(&dlg);
        QVector<flux::tools::Entry> entries = {
            {QStringLiteral("1. Quick preview"), {QStringLiteral("preview")}, QStringLiteral("Extra: file path")},
            {QStringLiteral("3. Tabs saved as groups"), {QStringLiteral("smart"), QStringLiteral("add")}, QStringLiteral("Extra: NAME --folder DIR --query \"type=video and size>1\"")},
            {QStringLiteral("4. Duplicate finder"), {QStringLiteral("duplicates")}, QStringLiteral("Extra: folder")},
            {QStringLiteral("5. Large file finder"), {QStringLiteral("large")}, QStringLiteral("Extra: folder --min 500 --top 20")},
            {QStringLiteral("6. Disk usage map"), {QStringLiteral("diskmap")}, QStringLiteral("Extra: folder --html --out map.html")},
            {QStringLiteral("7. Smart folders"), {QStringLiteral("smart"), QStringLiteral("run")}, QStringLiteral("Extra: optional folder name")},
            {QStringLiteral("8. Tags, colours and ratings"), {QStringLiteral("tags"), QStringLiteral("list")}, QStringLiteral("Add: tags tag FILE --value work | rate FILE --value 5 | filter --value work")},
            {QStringLiteral("9. Bulk rename"), {QStringLiteral("rename")}, QStringLiteral("Extra: files --pattern \"photo-{n}\" [--apply]")},
            {QStringLiteral("10. Batch convert"), {QStringLiteral("convert")}, QStringLiteral("Extra: files --to webp --quality 85")},
            {QStringLiteral("11. Batch resize and compress"), {QStringLiteral("resize")}, QStringLiteral("Extra: files --max 1600 --quality 80")},
            {QStringLiteral("12. Copy path, copy checksum"), {QStringLiteral("checksum")}, QStringLiteral("Extra: file path (prints path and sha256)")},
            {QStringLiteral("13. Undo for file actions"), {QStringLiteral("undo")}, QStringLiteral("Extra: step | status")},
            {QStringLiteral("14. Queue for big copies"), {QStringLiteral("queue"), QStringLiteral("list")}, QStringLiteral("Add: queue add SRC DST, then run/pause/resume/cancel")},
            {QStringLiteral("15. Open terminal here / in Flux AI"), {QStringLiteral("checksum")}, QStringLiteral("Use the file path shown above with flux-terminal or Flux AI")},
            {QStringLiteral("16. Archive manager"), {QStringLiteral("archive"), QStringLiteral("create")}, QStringLiteral("Extra: --out a.zip files... or: archive extract a.zip --dest DIR")},
            {QStringLiteral("32. Mobile view over Flux Link"), {QStringLiteral("send")}, QStringLiteral("Extra: file to send to your iPad over Flux Link")},
        };
        auto *panel = new flux::tools::Panel(QStringLiteral("/usr/local/bin/flux-files-tools"), entries, &dlg);
        const QString sel = selectedPath();
        if (!sel.isEmpty()) panel->setExtra(sel);
        lay->addWidget(panel, 1);
        dlg.exec();
    });

    setFolder(cleanFolder(startPath));
}

void FileWindow::setFolder(const QString &path)
{
    m_folder = cleanFolder(path);
    refresh();
}

void FileWindow::refresh()
{
    m_path->setText(m_folder);
    m_list->clear();

    QFileInfoList entries = QDir(m_folder).entryInfoList(
        QDir::AllEntries | QDir::NoDotAndDotDot, QDir::DirsFirst | QDir::Name | QDir::IgnoreCase);
    for (const QFileInfo &fi : entries) {
        const QString name = fi.fileName();
        auto *item = new QListWidgetItem((fi.isDir() ? QStringLiteral("[dir]  ") : QStringLiteral("       ")) + name, m_list);
        item->setData(Qt::UserRole, fi.absoluteFilePath());
        item->setToolTip(fi.absoluteFilePath());
    }
    setWindowTitle(QStringLiteral("Flux Files - %1").arg(m_folder));
    m_status->setText(QStringLiteral("%1 items").arg(entries.size()));
    if (m_preview) m_preview->clear();
    writeContext();
}

QString FileWindow::selectedPath() const
{
    const QListWidgetItem *item = m_list->currentItem();
    return item ? item->data(Qt::UserRole).toString() : QString();
}

void FileWindow::writeContext()
{
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runtime.isEmpty()) return;
    const QString dir = QDir(runtime).filePath(QStringLiteral("flux/ai/context"));
    QDir().mkpath(dir);

    QJsonObject ctx;
    ctx.insert(QStringLiteral("app"), QStringLiteral("flux-files"));
    ctx.insert(QStringLiteral("pid"), QCoreApplication::applicationPid());
    ctx.insert(QStringLiteral("folder"), m_folder);
    const QString selected = selectedPath();
    ctx.insert(QStringLiteral("selection"), selected);
    ctx.insert(QStringLiteral("private"), false);

    if (!selected.isEmpty()) {
        const QFileInfo fi(selected);
        ctx.insert(QStringLiteral("name"), fi.fileName());
        if (fi.isFile() && fi.size() <= 65536) {
            QFile f(selected);
            if (f.open(QIODevice::ReadOnly)) {
                const QByteArray data = f.read(65537);
                const bool binary = data.contains('\0');
                if (!binary && data.size() <= 65536)
                    ctx.insert(QStringLiteral("text"), QString::fromUtf8(data));
                else
                    ctx.insert(QStringLiteral("text_omitted"), binary ? QStringLiteral("binary file") : QStringLiteral("file is too large"));
            }
        } else if (fi.isFile()) {
            ctx.insert(QStringLiteral("text_omitted"), QStringLiteral("file is too large"));
        }
    }

    QFile out(QDir(dir).filePath(QString::number(QCoreApplication::applicationPid()) + QStringLiteral(".json")));
    if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        out.write(QJsonDocument(ctx).toJson(QJsonDocument::Compact));
        out.close();
    }
}

void FileWindow::openPath(const QString &path)
{
    const QFileInfo fi(path);
    if (fi.isDir()) {
        setFolder(fi.absoluteFilePath());
        return;
    }
    if (!fi.exists()) return;
    QDesktopServices::openUrl(QUrl::fromLocalFile(fi.absoluteFilePath()));
}

void FileWindow::openSelected()
{
    const QString path = selectedPath();
    if (!path.isEmpty()) openPath(path);
}

void FileWindow::goUp()
{
    QDir dir(m_folder);
    if (dir.cdUp()) setFolder(dir.absolutePath());
}

void FileWindow::goHome()
{
    setFolder(QDir::homePath());
}

void FileWindow::pathEntered()
{
    setFolder(m_path->text().trimmed());
}

void FileWindow::newFolder()
{
    bool ok = false;
    const QString name = QInputDialog::getText(this, QStringLiteral("New folder"), QStringLiteral("Folder name:"),
                                               QLineEdit::Normal, QString(), &ok).trimmed();
    if (!ok || name.isEmpty() || name.contains(QLatin1Char('/')) || name == QStringLiteral(".") || name == QStringLiteral("..")) return;
    if (!QDir(m_folder).mkdir(name)) {
        QMessageBox::warning(this, QStringLiteral("New folder"), QStringLiteral("Could not create that folder."));
        return;
    }
    refresh();
}

void FileWindow::renameSelected()
{
    const QString path = selectedPath();
    if (path.isEmpty()) return;
    const QFileInfo fi(path);
    bool ok = false;
    const QString name = QInputDialog::getText(this, QStringLiteral("Rename"), QStringLiteral("New name:"),
                                               QLineEdit::Normal, fi.fileName(), &ok).trimmed();
    if (!ok || name.isEmpty() || name.contains(QLatin1Char('/')) || name == QStringLiteral(".") || name == QStringLiteral("..")) return;
    const QString target = QDir(fi.absolutePath()).filePath(name);
    if (QFileInfo::exists(target) || !QFile::rename(path, target)) {
        QMessageBox::warning(this, QStringLiteral("Rename"), QStringLiteral("Could not rename that item. The name may already exist."));
        return;
    }
    refresh();
}

void FileWindow::trashSelected()
{
    const QString path = selectedPath();
    if (path.isEmpty()) return;
    const auto answer = QMessageBox::question(this, QStringLiteral("Move to trash"),
        QStringLiteral("Move this item to the trash?\n\n%1").arg(path));
    if (answer != QMessageBox::Yes) return;
    if (!QFile::moveToTrash(path)) {
        QMessageBox::warning(this, QStringLiteral("Move to trash"), QStringLiteral("Could not move that item to the trash."));
        return;
    }
    refresh();
}

void FileWindow::selectionChanged()
{
    writeContext();
    const QString path = selectedPath();
    if (!m_preview || path.isEmpty()) return;
    QProcess p;
    p.start(QStringLiteral("/usr/local/bin/flux-files-tools"), {QStringLiteral("preview"), path});
    if (p.waitForFinished(4000)) {
        const QByteArray out = p.readAllStandardOutput();
        const QJsonObject o = QJsonDocument::fromJson(out).object();
        if (o.contains(QStringLiteral("text"))) m_preview->setPlainText(o.value(QStringLiteral("text")).toString());
        else m_preview->setPlainText(QString::fromUtf8(out.left(8000)));
    }
}
