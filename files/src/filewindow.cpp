#include "filewindow.h"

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
    setStyleSheet(QStringLiteral(
        "QMainWindow, QWidget { background:#11161b; color:#d8e0e6; }"
        "QLineEdit { background:#1b232b; color:#eef3f7; border:1px solid #2d3a45; border-radius:8px; padding:8px; font-size:15px; }"
        "QListWidget { background:#10151a; border:1px solid #27323b; border-radius:8px; font-size:15px; }"
        "QListWidget::item { padding:9px 8px; }"
        "QListWidget::item:selected { background:#27404a; color:#ffffff; }"
        "QPushButton { background:#1d2a33; color:#e6edf3; border:1px solid #33434f; border-radius:8px; padding:10px 14px; font-size:14px; min-height:42px; }"
        "QPushButton:hover { background:#263844; }"
        "QLabel { color:#9fb0bd; }"));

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

    m_list = new QListWidget(central);
    m_list->setSelectionMode(QAbstractItemView::SingleSelection);
    layout->addWidget(m_list, 1);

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
}
