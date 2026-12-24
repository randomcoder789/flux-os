#pragma once

#include <QMainWindow>
#include <QString>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QWidget>

class QLabel;
class QPlainTextEdit;
class QLineEdit;
class QListWidget;

class FileWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit FileWindow(const QString &startPath = QString(), QWidget *parent = nullptr);
    void setFolder(const QString &path);
    void writeContext();

private slots:
    void goUp();
    void goHome();
    void openSelected();
    void newFolder();
    void renameSelected();
    void trashSelected();
    void selectionChanged();
    void pathEntered();

private:
    QString m_folder;
    QLineEdit *m_path = nullptr;
    QLabel *m_status = nullptr;
    QListWidget *m_list = nullptr;
    QPlainTextEdit *m_preview = nullptr;

    void refresh();
    QString selectedPath() const;
    void openPath(const QString &path);
};
