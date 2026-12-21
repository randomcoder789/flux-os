#pragma once

#include <QDateTime>
#include <QHash>
#include <QMainWindow>
#include <QStringList>
#include <QUrl>
#include <QVector>
#include <QWebEnginePage>
#include <QAction>
#include <QLabel>
#include <QLineEdit>
#include <QMenu>
#include <QString>
#include <QTabWidget>
#include <QTimer>
#include <QToolButton>
#include <QWebEngineDownloadRequest>
#include <QWebEngineProfile>
#include <QWebEngineView>
#include <QWidget>

class AdBlock;
class QAction;
class QLabel;
class QLineEdit;
class QMenu;
class QTabWidget;
class QTimer;
class QToolButton;
class QWebEngineDownloadRequest;
class QWebEngineProfile;
class QWebEngineView;

class BrowserWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit BrowserWindow(AdBlock *adblock, QWebEngineProfile *profile = nullptr,
                           bool privateMode = false, QWidget *parent = nullptr);
    ~BrowserWindow() override;

    void openUrl(const QUrl &url);
    bool isPrivate() const { return m_private; }

private slots:
    void addTab(const QUrl &url = QUrl());
    void closeTab(int index);
    void currentTabChanged(int index);
    void back();
    void forward();
    void reload();
    void stop();
    void goHome();
    void navigateFromAddress();
    void newPrivateWindow();
    void bookmarkCurrent();
    void showFindBar();
    void findNext();
    void findPrevious();
    void zoomIn();
    void zoomOut();
    void zoomReset();
    void toggleFullScreen();
    void printToPdf();
    void toggleKeyboard();
    void handleDownload(QWebEngineDownloadRequest *download);
    void sleepIdleTabs();
    void toggleShieldMenu();
    void updateShield();

private:
    struct TabState {
        QWebEngineView *view = nullptr;
        QWidget *overlay = nullptr;
        QLabel *overlayLabel = nullptr;
        QUrl url;
        QString title;
        qint64 lastActiveMs = 0;
        bool sleeping = false;
        int blocked = 0;
    };

    QWebEngineView *currentView() const;
    TabState *currentState();
    TabState *stateForPage(QWidget *page);
    QWidget *pageForView(QWebEngineView *view) const;
    void wirePage(QWidget *page, QWebEngineView *view);
    void sleepTab(QWidget *page, TabState &state);
    void wakeTab(QWidget *page, TabState &state);
    void updateTabTitle(QWidget *page);
    void injectCosmeticFilters(QWidget *page);
    void refreshBookmarksMenu();
    void refreshHistoryMenu();
    void refreshDownloadsMenu();
    void addHistory(const QString &title, const QUrl &url);
    void addDownload(const QString &path);
    // Writes the opt-in AI panel context for the active tab. Never runs for
    // private windows or while a private window is open.
    void writeContext();
    QStringList readRecords(const QString &key) const;
    void writeRecords(const QString &key, const QStringList &records);
    QUrl normalizeUrl(const QString &text) const;

    AdBlock *m_adblock = nullptr;
    QWebEngineProfile *m_profile = nullptr;
    bool m_private = false;
    bool m_ownsProfile = false;
    QTabWidget *m_tabs = nullptr;
    QLineEdit *m_address = nullptr;
    QToolButton *m_back = nullptr;
    QToolButton *m_forward = nullptr;
    QToolButton *m_reload = nullptr;
    QToolButton *m_shield = nullptr;
    QToolButton *m_menuButton = nullptr;
    QWidget *m_findBar = nullptr;
    QLineEdit *m_findEdit = nullptr;
    QLabel *m_status = nullptr;
    QTimer *m_sleepTimer = nullptr;
    QTimer *m_contextTimer = nullptr;
    QHash<QWidget *, TabState> m_states;
    QVector<QWidget *> m_pages;
    QStringList m_sessionDownloads;
    QWebEnginePage::FindFlags m_findFlags;
    int m_sleepMinutes = 5;
};
