#pragma once

#include <QMainWindow>
#include <QString>
#include <QVector>
#include <QCheckBox>
#include <QCloseEvent>
#include <QComboBox>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QTabWidget>
#include <QTimer>
#include <QWidget>

#include "catalog.h"

class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;
class QListWidget;
class QPlainTextEdit;
class QPushButton;
class QTabWidget;
class QTimer;

namespace flux::red {

class PtyRunner;
class Store;

class RedWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit RedWindow(QWidget *parent = nullptr);
    ~RedWindow() override;

protected:
    void closeEvent(QCloseEvent *event) override;

private slots:
    void filterTools();
    void toolChanged();
    void runTool();
    void stopTool();
    void toggleFakeNetwork(bool on);
    void startKeylogger();
    void startLab();
    void showLabGuide();
    void addFinding();
    void deleteFinding();
    void addScope();
    void deleteScope();
    void addEvidence();
    void previewReport();
    void exportReport();
    void refreshFindings();
    void refreshScopes();
    void refreshEvidence();
    void refreshAudit();
    void writeContext();
    void onOutput(const QString &text);
    void onFinished(int exitCode, const QString &status);

private:
    Store *m_store = nullptr;
    PtyRunner *m_runner = nullptr;
    bool m_running = false;
    bool m_fakeNetwork = false;
    bool m_keylogger = false;
    qint64 m_runId = 0;
    QPlainTextEdit *m_console = nullptr;

    QComboBox *m_category = nullptr;
    QListWidget *m_tools = nullptr;
    QLabel *m_toolInfo = nullptr;
    QLineEdit *m_target = nullptr;
    QLineEdit *m_options = nullptr;
    QCheckBox *m_risky = nullptr;
    QPushButton *m_run = nullptr;
    QPushButton *m_stop = nullptr;
    QPushButton *m_fakeNet = nullptr;
    QPushButton *m_keylogButton = nullptr;
    QPushButton *m_labButton = nullptr;
    QLabel *m_banner = nullptr;
    QTabWidget *m_consoleTabs = nullptr;

    QLineEdit *m_findingTitle = nullptr;
    QComboBox *m_findingSeverity = nullptr;
    QLineEdit *m_findingTarget = nullptr;
    QLineEdit *m_findingNotes = nullptr;
    QListWidget *m_findingList = nullptr;
    QLineEdit *m_scopeProgram = nullptr;
    QLineEdit *m_scopeAsset = nullptr;
    QLineEdit *m_scopeRules = nullptr;
    QCheckBox *m_scopeIn = nullptr;
    QListWidget *m_scopeList = nullptr;
    QListWidget *m_evidenceList = nullptr;
    QPlainTextEdit *m_audit = nullptr;
    QTimer *m_contextTimer = nullptr;

    const Tool *currentTool() const;
    QVector<const Tool *> filteredTools() const;
    void startCommand(const QString &program, const QStringList &args, const QString &toolId,
                      const QString &display, bool risky, const QString &workdir = QString());
    void updateControls();
    void appendConsole(const QString &text);
    QString consoleText() const;
    QString reportHtml(bool draft) const;
    QString installMessage(const Tool &tool) const;
};

} // namespace flux::red
