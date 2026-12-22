#include "browserwindow.h"
#include "adblock.h"
#include "fluxwebpage.h"

#include <QAction>
#include <QApplication>
#include <QClipboard>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QMenu>
#include <QMessageBox>
#include <QProcess>
#include <QPushButton>
#include <QSettings>
#include <QStackedLayout>
#include <QStandardPaths>
#include <QStatusBar>
#include <QTabBar>
#include <QTabWidget>
#include <QTimer>
#include <QToolButton>
#include <QUrl>
#include <QVBoxLayout>
#include <QVariant>
#include <QWebEngineDownloadRequest>
#include <QWebEngineFullScreenRequest>
#include <QWebEnginePage>
#include <QWebEngineProfile>
#include <QWebEngineSettings>
#include <QWebEngineView>
#include <QByteArray>
#include <QCoreApplication>
#include <QFileDevice>
#include <QIODevice>
#include <QPoint>
#include <QWidget>

namespace {
// Number of private browser windows in this process. While at least one is
// open, no browser window writes AI context, so private pages cannot leak.
int g_privateWindows = 0;

QString browserContextFile()
{
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runtime.isEmpty()) return QString();
    return QDir(runtime).filePath(QStringLiteral("flux/ai/context/%1.json")
                                  .arg(QCoreApplication::applicationPid()));
}

QString browserConfigPath()
{
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation))
        .filePath(QStringLiteral("flux/flux-browser.conf"));
}

QString sanitizeField(QString s)
{
    s.replace(QLatin1Char('\t'), QLatin1Char(' '));
    s.replace(QLatin1Char('\n'), QLatin1Char(' '));
    s.replace(QLatin1Char('\r'), QLatin1Char(' '));
    return s.trimmed();
}

QToolButton *makeButton(const QString &text, const QString &tip, QWidget *parent)
{
    auto *b = new QToolButton(parent);
    b->setText(text);
    b->setToolTip(tip);
    b->setAccessibleName(tip);
    b->setAutoRaise(false);
    b->setMinimumHeight(48);
    b->setMinimumWidth(64);
    return b;
}
} // namespace

BrowserWindow::BrowserWindow(AdBlock *adblock, QWebEngineProfile *profile,
                             bool privateMode, QWidget *parent)
    : QMainWindow(parent), m_adblock(adblock), m_private(privateMode)
{
    setAttribute(Qt::WA_DeleteOnClose);
    if (profile) {
        m_profile = profile;
    } else if (m_private) {
        m_profile = new QWebEngineProfile(this); // off-the-record: no persistent cookies or cache
        m_profile->setHttpCacheType(QWebEngineProfile::MemoryHttpCache);
        m_profile->setPersistentCookiesPolicy(QWebEngineProfile::NoPersistentCookies);
        m_ownsProfile = true;
    } else {
        m_profile = QWebEngineProfile::defaultProfile();
    }
    if (m_ownsProfile && m_adblock) m_profile->setUrlRequestInterceptor(m_adblock);

    if (m_private) {
        ++g_privateWindows;
        const QString cf = browserContextFile();
        if (!cf.isEmpty()) QFile::remove(cf);
    }

    QSettings settings(browserConfigPath(), QSettings::IniFormat);
    m_sleepMinutes = qBound(1, settings.value(QStringLiteral("tabSleepMinutes"), 5).toInt(), 240);
    if (qEnvironmentVariableIsSet("FLUX_BROWSER_SLEEP_MINUTES")) {
        bool ok = false;
        const int v = qEnvironmentVariableIntValue("FLUX_BROWSER_SLEEP_MINUTES", &ok);
        if (ok) m_sleepMinutes = qBound(1, v, 240);
    }

    setWindowTitle(m_private ? QStringLiteral("Flux Browser (Private)") : QStringLiteral("Flux Browser"));
    resize(1280, 800);

    auto *central = new QWidget(this);
    auto *outer = new QVBoxLayout(central);
    outer->setContentsMargins(6, 6, 6, 0);
    outer->setSpacing(4);

    // Tab strip. The "+" corner button is big enough to tap.
    m_tabs = new QTabWidget(central);
    m_tabs->setDocumentMode(true);
    m_tabs->setMovable(true);
    m_tabs->setTabsClosable(true);
    m_tabs->setElideMode(Qt::ElideRight);
    auto *newTab = makeButton(QStringLiteral("+"), QStringLiteral("New tab"), m_tabs);
    newTab->setMinimumWidth(52);
    m_tabs->setCornerWidget(newTab, Qt::TopRightCorner);
    connect(newTab, &QToolButton::clicked, this, [this] { addTab(); });
    connect(m_tabs, &QTabWidget::tabCloseRequested, this, &BrowserWindow::closeTab);
    connect(m_tabs, &QTabWidget::currentChanged, this, &BrowserWindow::currentTabChanged);

    // Toolbar.
    auto *toolbar = new QWidget(central);
    auto *row = new QHBoxLayout(toolbar);
    row->setContentsMargins(0, 0, 0, 0);
    row->setSpacing(6);
    m_back = makeButton(QStringLiteral("Back"), QStringLiteral("Back"), toolbar);
    m_forward = makeButton(QStringLiteral("Forward"), QStringLiteral("Forward"), toolbar);
    m_reload = makeButton(QStringLiteral("Reload"), QStringLiteral("Reload page (turns into Stop while loading)"), toolbar);
    auto *home = makeButton(QStringLiteral("Home"), QStringLiteral("Home page"), toolbar);
    m_address = new QLineEdit(toolbar);
    m_address->setPlaceholderText(QStringLiteral("Search or enter address"));
    m_address->setClearButtonEnabled(true);
    m_address->setMinimumHeight(48);
    m_shield = makeButton(QStringLiteral("Shield: 0"), QStringLiteral("Ad block for this page and site"), toolbar);
    auto *keyboard = makeButton(QStringLiteral("Keyboard"), QStringLiteral("Show or hide the on-screen keyboard"), toolbar);
    m_menuButton = makeButton(QStringLiteral("Menu"), QStringLiteral("Browser menu"), toolbar);
    m_menuButton->setPopupMode(QToolButton::InstantPopup);
    row->addWidget(m_back);
    row->addWidget(m_forward);
    row->addWidget(m_reload);
    row->addWidget(home);
    row->addWidget(m_address, 1);
    row->addWidget(m_shield);
    row->addWidget(keyboard);
    row->addWidget(m_menuButton);

    connect(m_back, &QToolButton::clicked, this, &BrowserWindow::back);
    connect(m_forward, &QToolButton::clicked, this, &BrowserWindow::forward);
    connect(m_reload, &QToolButton::clicked, this, &BrowserWindow::reload);
    connect(home, &QToolButton::clicked, this, &BrowserWindow::goHome);
    connect(m_address, &QLineEdit::returnPressed, this, &BrowserWindow::navigateFromAddress);
    connect(m_shield, &QToolButton::clicked, this, &BrowserWindow::toggleShieldMenu);
    connect(keyboard, &QToolButton::clicked, this, &BrowserWindow::toggleKeyboard);

    // Find bar. Hidden until needed.
    m_findBar = new QWidget(central);
    auto *findRow = new QHBoxLayout(m_findBar);
    findRow->setContentsMargins(0, 0, 0, 0);
    findRow->setSpacing(6);
    m_findEdit = new QLineEdit(m_findBar);
    m_findEdit->setPlaceholderText(QStringLiteral("Find on page"));
    m_findEdit->setMinimumHeight(44);
    auto *findNextBtn = makeButton(QStringLiteral("Next"), QStringLiteral("Find next"), m_findBar);
    auto *findPrevBtn = makeButton(QStringLiteral("Previous"), QStringLiteral("Find previous"), m_findBar);
    auto *findCloseBtn = makeButton(QStringLiteral("Close"), QStringLiteral("Close find bar"), m_findBar);
    findRow->addWidget(m_findEdit, 1);
    findRow->addWidget(findPrevBtn);
    findRow->addWidget(findNextBtn);
    findRow->addWidget(findCloseBtn);
    m_findBar->hide();
    connect(findNextBtn, &QToolButton::clicked, this, &BrowserWindow::findNext);
    connect(findPrevBtn, &QToolButton::clicked, this, &BrowserWindow::findPrevious);
    connect(findCloseBtn, &QToolButton::clicked, this, [this] {
        m_findBar->hide();
        if (auto *v = currentView()) v->setFocus();
    });
    connect(m_findEdit, &QLineEdit::returnPressed, this, &BrowserWindow::findNext);

    outer->addWidget(m_tabs, 1);
    outer->addWidget(toolbar);
    outer->addWidget(m_findBar);
    setCentralWidget(central);

    m_status = new QLabel(this);
    statusBar()->addWidget(m_status, 1);
    statusBar()->setSizeGripEnabled(false);

    // Menu: every feature not on the main toolbar lives here.
    auto *menu = new QMenu(this);
    auto *newTabAct = menu->addAction(QStringLiteral("New tab"));
    newTabAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+T")));
    connect(newTabAct, &QAction::triggered, this, [this] { addTab(); });
    auto *privateAct = menu->addAction(QStringLiteral("New private window"));
    privateAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+Shift+N")));
    connect(privateAct, &QAction::triggered, this, &BrowserWindow::newPrivateWindow);
    auto *bookmarkAct = menu->addAction(QStringLiteral("Bookmark this page"));
    bookmarkAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+D")));
    connect(bookmarkAct, &QAction::triggered, this, &BrowserWindow::bookmarkCurrent);
    auto *bookmarksMenu = menu->addMenu(QStringLiteral("Bookmarks"));
    connect(bookmarksMenu, &QMenu::aboutToShow, this, &BrowserWindow::refreshBookmarksMenu);
    auto *historyMenu = menu->addMenu(QStringLiteral("History"));
    connect(historyMenu, &QMenu::aboutToShow, this, &BrowserWindow::refreshHistoryMenu);
    auto *downloadsMenu = menu->addMenu(QStringLiteral("Downloads"));
    connect(downloadsMenu, &QMenu::aboutToShow, this, &BrowserWindow::refreshDownloadsMenu);
    menu->addSeparator();
    auto *findAct = menu->addAction(QStringLiteral("Find in page"));
    findAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+F")));
    connect(findAct, &QAction::triggered, this, &BrowserWindow::showFindBar);
    auto *zoomInAct = menu->addAction(QStringLiteral("Zoom in"));
    zoomInAct->setShortcut(QKeySequence(QStringLiteral("Ctrl++")));
    connect(zoomInAct, &QAction::triggered, this, &BrowserWindow::zoomIn);
    auto *zoomOutAct = menu->addAction(QStringLiteral("Zoom out"));
    zoomOutAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+-")));
    connect(zoomOutAct, &QAction::triggered, this, &BrowserWindow::zoomOut);
    auto *zoomResetAct = menu->addAction(QStringLiteral("Actual size (100%)"));
    zoomResetAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+0")));
    connect(zoomResetAct, &QAction::triggered, this, &BrowserWindow::zoomReset);
    menu->addSeparator();
    auto *fullAct = menu->addAction(QStringLiteral("Full screen"));
    fullAct->setShortcut(QKeySequence(QStringLiteral("F11")));
    connect(fullAct, &QAction::triggered, this, &BrowserWindow::toggleFullScreen);
    auto *pdfAct = menu->addAction(QStringLiteral("Print to PDF"));
    connect(pdfAct, &QAction::triggered, this, &BrowserWindow::printToPdf);
    auto *keyboardAct = menu->addAction(QStringLiteral("On-screen keyboard"));
    connect(keyboardAct, &QAction::triggered, this, &BrowserWindow::toggleKeyboard);
    menu->addSeparator();
    auto *quitAct = menu->addAction(QStringLiteral("Close window"));
    quitAct->setShortcut(QKeySequence(QStringLiteral("Ctrl+Q")));
    connect(quitAct, &QAction::triggered, this, &QWidget::close);
    m_menuButton->setMenu(menu);

    connect(m_profile, &QWebEngineProfile::downloadRequested, this, &BrowserWindow::handleDownload);
    connect(m_adblock, &AdBlock::requestBlocked, this, [this](const QUrl &, const QString &host) {
        const QString blockedHost = host.trimmed().toLower();
        for (auto it = m_states.begin(); it != m_states.end(); ++it) {
            TabState &st = it.value();
            const QString pageHost = st.url.host().toLower();
            if (blockedHost.isEmpty() || pageHost.isEmpty() || pageHost == blockedHost
                || pageHost.endsWith(QLatin1Char('.') + blockedHost)
                || blockedHost.endsWith(QLatin1Char('.') + pageHost)) {
                st.blocked += 1;
            }
        }
        updateShield();
    });

    // Tab sleep timer. It checks every 30 seconds; no page scripts or
    // extensions run to do this work.
    // AI panel context: text, URL and title, only while this window is active.
    m_contextTimer = new QTimer(this);
    m_contextTimer->setInterval(1500);
    connect(m_contextTimer, &QTimer::timeout, this, &BrowserWindow::writeContext);
    m_contextTimer->start();

    m_sleepTimer = new QTimer(this);
    m_sleepTimer->setInterval(30000);
    connect(m_sleepTimer, &QTimer::timeout, this, &BrowserWindow::sleepIdleTabs);
    m_sleepTimer->start();

    addTab();
}

BrowserWindow::~BrowserWindow()
{
    if (m_private) {
        if (g_privateWindows > 0) --g_privateWindows;
    } else if (g_privateWindows == 0) {
        const QString cf = browserContextFile();
        if (!cf.isEmpty()) QFile::remove(cf);
    }
}

QWebEngineView *BrowserWindow::currentView() const
{
    QWidget *page = m_tabs ? m_tabs->currentWidget() : nullptr;
    TabState *st = const_cast<BrowserWindow *>(this)->stateForPage(page);
    return st ? st->view : nullptr;
}

BrowserWindow::TabState *BrowserWindow::currentState()
{
    QWidget *page = m_tabs ? m_tabs->currentWidget() : nullptr;
    return stateForPage(page);
}

BrowserWindow::TabState *BrowserWindow::stateForPage(QWidget *page)
{
    auto it = m_states.find(page);
    return it == m_states.end() ? nullptr : &it.value();
}

QWidget *BrowserWindow::pageForView(QWebEngineView *view) const
{
    for (auto it = m_states.constBegin(); it != m_states.constEnd(); ++it) {
        if (it.value().view == view) return it.key();
    }
    return nullptr;
}

void BrowserWindow::openUrl(const QUrl &url)
{
    if (!m_tabs->currentWidget()) addTab();
    if (m_tabs->count() == 1) {
        TabState *st = currentState();
        if (st && st->url.isEmpty() && !st->view->url().isValid()) {
            st->view->setUrl(url);
            return;
        }
    }
    addTab(url);
}

void BrowserWindow::addTab(const QUrl &url)
{
    auto *page = new QWidget(m_tabs);
    auto *stack = new QStackedLayout(page);
    stack->setContentsMargins(0, 0, 0, 0);
    auto *view = new QWebEngineView(page);
    view->setPage(new FluxWebPage(m_profile, view));
    view->settings()->setAttribute(QWebEngineSettings::JavascriptEnabled, true);
    view->settings()->setAttribute(QWebEngineSettings::JavascriptCanOpenWindows, true);
    view->settings()->setAttribute(QWebEngineSettings::LocalStorageEnabled, !m_private);
    view->settings()->setAttribute(QWebEngineSettings::PluginsEnabled, false);
    view->settings()->setAttribute(QWebEngineSettings::FullScreenSupportEnabled, true);

    auto *overlay = new QWidget(page);
    overlay->setStyleSheet(QStringLiteral("background:#101418; color:#d8e0e6;"));
    auto *overlayLayout = new QVBoxLayout(overlay);
    auto *overlayLabel = new QLabel(QStringLiteral("This tab is sleeping.\nTap the tab to wake it."), overlay);
    overlayLabel->setAlignment(Qt::AlignCenter);
    overlayLabel->setWordWrap(true);
    overlayLabel->setStyleSheet(QStringLiteral("font-size:20px; padding:24px;"));
    auto *wake = makeButton(QStringLiteral("Wake tab"), QStringLiteral("Wake this sleeping tab"), overlay);
    wake->setMinimumHeight(56);
    overlayLayout->addStretch(1);
    overlayLayout->addWidget(overlayLabel);
    overlayLayout->addWidget(wake, 0, Qt::AlignHCenter);
    overlayLayout->addStretch(1);
    overlay->hide();

    stack->addWidget(view);
    stack->addWidget(overlay);

    TabState st;
    st.view = view;
    st.overlay = overlay;
    st.overlayLabel = overlayLabel;
    st.url = url;
    st.lastActiveMs = QDateTime::currentMSecsSinceEpoch();
    m_states.insert(page, st);
    m_pages.append(page);

    const int idx = m_tabs->addTab(page, QStringLiteral("New tab"));
    m_tabs->setCurrentIndex(idx);
    connect(wake, &QToolButton::clicked, this, [this, page] {
        TabState *s = stateForPage(page);
        if (s) wakeTab(page, *s);
    });
    wirePage(page, view);

    if (url.isValid() && !url.isEmpty()) view->setUrl(url);
    else view->setUrl(QUrl(QStringLiteral("https://duckduckgo.com/")));
    view->setFocus();
    updateShield();
}

void BrowserWindow::wirePage(QWidget *page, QWebEngineView *view)
{
    QWebEnginePage *wp = view->page();
    connect(wp, &QWebEnginePage::urlChanged, this, [this, page](const QUrl &url) {
        TabState *st = stateForPage(page);
        if (!st) return;
        st->url = url;
        if (!m_private && url.isValid() && (url.scheme() == QStringLiteral("http") || url.scheme() == QStringLiteral("https"))) {
            addHistory(st->title, url);
        }
        if (m_tabs->currentWidget() == page) {
            m_address->setText(url.toString());
            updateShield();
        }
    });
    connect(wp, &QWebEnginePage::titleChanged, this, [this, page](const QString &title) {
        TabState *st = stateForPage(page);
        if (!st) return;
        st->title = title;
        updateTabTitle(page);
    });
    connect(view, &QWebEngineView::loadProgress, this, [this, page](int progress) {
        if (m_tabs->currentWidget() == page) m_status->setText(QStringLiteral("Loading %1%").arg(progress));
    });
    connect(view, &QWebEngineView::loadStarted, this, [this, page] {
        TabState *st = stateForPage(page);
        if (st && m_tabs->currentWidget() == page) {
            m_reload->setText(QStringLiteral("Stop"));
            st->lastActiveMs = QDateTime::currentMSecsSinceEpoch();
        }
    });
    connect(view, &QWebEngineView::loadFinished, this, [this, page](bool ok) {
        TabState *st = stateForPage(page);
        if (st && m_tabs->currentWidget() == page) {
            m_reload->setText(QStringLiteral("Reload"));
            m_status->setText(ok ? QStringLiteral("Ready") : QStringLiteral("Load failed"));
            m_address->setText(st->view->url().toString());
        }
        injectCosmeticFilters(page);
    });
    connect(wp, &QWebEnginePage::linkHovered, this, [this](const QString &url) {
        if (!url.isEmpty()) m_status->setText(url);
    });
    connect(wp, &QWebEnginePage::fullScreenRequested, this, [this](QWebEngineFullScreenRequest request) {
        request.accept();
        if (request.toggleOn()) showFullScreen(); else showNormal();
    });
    connect(wp, &QWebEnginePage::pdfPrintingFinished, this, [this](const QString &path, bool ok) {
        m_status->setText(ok ? QStringLiteral("PDF saved: %1").arg(path) : QStringLiteral("PDF print failed"));
        if (ok) QMessageBox::information(this, QStringLiteral("Print to PDF"), QStringLiteral("Saved PDF to:\n%1").arg(path));
    });
}

void BrowserWindow::writeContext()
{
    if (m_private || g_privateWindows > 0) return;
    if (!isActiveWindow()) return;
    TabState *st = currentState();
    if (!st || !st->view) return;
    const QString file = browserContextFile();
    if (file.isEmpty()) return;
    if (!QDir().mkpath(QFileInfo(file).absolutePath())) return;

    const QString url = st->url.toString();
    const QString title = st->title;
    QWidget *tabPage = m_tabs->currentWidget();
    // Best effort: report only that a password or payment field has focus.
    // Field values are never read, stored or shared.
    const QString js = QStringLiteral(
        "(function(){var out={kind:'',text:''};try{"
        "var el=document.activeElement;"
        "var ty=el&&el.type?(el.type+'').toLowerCase():'';"
        "var ac=el&&el.getAttribute?(el.getAttribute('autocomplete')||'').toLowerCase():'';"
        "var tag=((el&&((el.name||'')+' '+(el.id||'')+' '+(el.placeholder||'')))||'').toLowerCase();"
        "if(ty==='password'||ac.indexOf('password')>=0)out.kind='password';"
        "else if(/^cc-/.test(ac)||/card|payment|cvv|cvc|billing/.test(tag))out.kind='payment';"
        "if(!out.kind)out.text=(document.body&&document.body.innerText)?document.body.innerText:'';"
        "}catch(e){}return out;})()");
    st->view->page()->runJavaScript(js, [this, tabPage, file, url, title](const QVariant &v) {
        if (m_private || g_privateWindows > 0) return;
        if (m_tabs->currentWidget() != tabPage) return;
        const QVariantMap m = v.toMap();
        const QString kind = m.value(QStringLiteral("kind")).toString();
        const bool sensitive = !kind.isEmpty();
        QString text = m.value(QStringLiteral("text")).toString();
        if (text.size() > 32768) text = text.left(32768) + QStringLiteral("\n[cut]");
        QJsonObject ctx;
        ctx.insert(QStringLiteral("app"), QStringLiteral("flux-browser"));
        ctx.insert(QStringLiteral("pid"), static_cast<qint64>(QCoreApplication::applicationPid()));
        ctx.insert(QStringLiteral("private"), false);
        ctx.insert(QStringLiteral("url"), url);
        ctx.insert(QStringLiteral("title"), title);
        ctx.insert(QStringLiteral("sensitive"), sensitive);
        ctx.insert(QStringLiteral("sensitive_kind"), kind);
        ctx.insert(QStringLiteral("text"), sensitive ? QString() : text);
        QFile out(file);
        if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
            out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
            out.write(QJsonDocument(ctx).toJson(QJsonDocument::Compact));
            out.close();
        }
    });
}

void BrowserWindow::injectCosmeticFilters(QWidget *page)
{
    TabState *st = stateForPage(page);
    if (!st || !st->view) return;
    const QString css = m_adblock->cosmeticCss(st->view->url());
    if (css.isEmpty()) return;
    const QByteArray encoded = css.toUtf8().toPercentEncoding();
    const QString js = QStringLiteral(
        "(function(){var id='flux-adblock-css';var s=document.getElementById(id);"
        "if(!s){s=document.createElement('style');s.id=id;(document.head||document.documentElement).appendChild(s);}"
        "s.textContent=decodeURIComponent('%1');})();").arg(QString::fromLatin1(encoded));
    st->view->page()->runJavaScript(js);
}

void BrowserWindow::updateTabTitle(QWidget *page)
{
    TabState *st = stateForPage(page);
    if (!st) return;
    QString title = st->title.trimmed();
    if (title.isEmpty()) title = st->url.host().isEmpty() ? QStringLiteral("New tab") : st->url.host();
    if (st->sleeping) title = QStringLiteral("zZ ") + title;
    const int idx = m_tabs->indexOf(page);
    if (idx >= 0) m_tabs->setTabText(idx, title.left(40));
    if (m_tabs->currentWidget() == page) setWindowTitle((m_private ? QStringLiteral("Flux Browser (Private)") : QStringLiteral("Flux Browser")) + QStringLiteral(" - ") + title);
}

void BrowserWindow::closeTab(int index)
{
    if (index < 0 || index >= m_tabs->count()) return;
    QWidget *page = m_tabs->widget(index);
    TabState st = m_states.take(page);
    m_pages.removeAll(page);
    m_tabs->removeTab(index);
    if (st.view) st.view->deleteLater();
    page->deleteLater();
    if (m_tabs->count() == 0) {
        addTab();
    }
    updateShield();
}

void BrowserWindow::currentTabChanged(int index)
{
    if (index < 0) return;
    QWidget *page = m_tabs->widget(index);
    TabState *st = stateForPage(page);
    if (st) {
        st->lastActiveMs = QDateTime::currentMSecsSinceEpoch();
        if (st->sleeping) wakeTab(page, *st);
        m_address->setText(st->url.toString());
    }
    updateShield();
}

void BrowserWindow::sleepIdleTabs()
{
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    const qint64 limit = qint64(m_sleepMinutes) * 60000;
    for (QWidget *page : m_pages) {
        if (!page || page == m_tabs->currentWidget()) continue;
        TabState *st = stateForPage(page);
        if (!st || st->sleeping || !st->view) continue;
        if (st->url.isEmpty() || !st->url.isValid()) continue;
        if (now - st->lastActiveMs >= limit) sleepTab(page, *st);
    }
}

void BrowserWindow::sleepTab(QWidget *page, TabState &state)
{
    if (state.sleeping || !state.view) return;
    state.url = state.view->url();
    state.sleeping = true;
    state.view->page()->setLifecycleState(QWebEnginePage::LifecycleState::Discarded);
    state.overlayLabel->setText(QStringLiteral("%1\n\nThis tab is sleeping to save memory.\nTap the tab to wake it.").arg(state.title.isEmpty() ? QStringLiteral("Tab") : state.title));
    state.overlay->show();
    state.overlay->raise();
    updateTabTitle(page);
}

void BrowserWindow::wakeTab(QWidget *page, TabState &state)
{
    if (!state.sleeping || !state.view) return;
    state.sleeping = false;
    state.overlay->hide();
    state.lastActiveMs = QDateTime::currentMSecsSinceEpoch();
    state.view->page()->setLifecycleState(QWebEnginePage::LifecycleState::Active);
    if (state.url.isValid() && !state.url.isEmpty()) state.view->setUrl(state.url);
    updateTabTitle(page);
    state.view->setFocus();
}

void BrowserWindow::back()
{
    if (auto *v = currentView()) v->back();
}

void BrowserWindow::forward()
{
    if (auto *v = currentView()) v->forward();
}

void BrowserWindow::reload()
{
    if (m_reload->text() == QStringLiteral("Stop")) { stop(); return; }
    if (auto *v = currentView()) v->reload();
}

void BrowserWindow::stop()
{
    if (auto *v = currentView()) v->stop();
    m_reload->setText(QStringLiteral("Reload"));
}

void BrowserWindow::goHome()
{
    QSettings settings(browserConfigPath(), QSettings::IniFormat);
    const QString home = settings.value(QStringLiteral("homeUrl"), QStringLiteral("https://duckduckgo.com/")).toString();
    openUrl(QUrl(home));
}

QUrl BrowserWindow::normalizeUrl(const QString &input) const
{
    QString text = input.trimmed();
    if (text.isEmpty()) return QUrl(QStringLiteral("https://duckduckgo.com/"));
    if (text.contains(QLatin1Char(' ')) || !text.contains(QLatin1Char('.'))) {
        return QUrl(QStringLiteral("https://duckduckgo.com/?q=") + QString::fromUtf8(QUrl::toPercentEncoding(text)));
    }
    if (!text.contains(QStringLiteral("://")) && !text.startsWith(QStringLiteral("about:"))) {
        text.prepend(QStringLiteral("https://"));
    }
    return QUrl(text);
}

void BrowserWindow::navigateFromAddress()
{
    if (auto *v = currentView()) v->setUrl(normalizeUrl(m_address->text()));
}

void BrowserWindow::newPrivateWindow()
{
    auto *w = new BrowserWindow(m_adblock, nullptr, true);
    w->show();
    w->openUrl(QUrl(QStringLiteral("https://duckduckgo.com/")));
}

QStringList BrowserWindow::readRecords(const QString &key) const
{
    if (m_private) return {};
    QSettings settings(browserConfigPath(), QSettings::IniFormat);
    return settings.value(key).toStringList();
}

void BrowserWindow::writeRecords(const QString &key, const QStringList &records)
{
    if (m_private) return;
    QDir().mkpath(QFileInfo(browserConfigPath()).absolutePath());
    QSettings settings(browserConfigPath(), QSettings::IniFormat);
    settings.setValue(key, records);
}

void BrowserWindow::addHistory(const QString &title, const QUrl &url)
{
    if (m_private) return;
    if (url.scheme() != QStringLiteral("http") && url.scheme() != QStringLiteral("https")) return;
    const QString entry = sanitizeField(title.isEmpty() ? url.host() : title) + QLatin1Char('\t') + url.toString();
    QStringList records = readRecords(QStringLiteral("history"));
    const QString suffix = QLatin1Char('\t') + url.toString();
    for (int i = records.size() - 1; i >= 0; --i) {
        if (records.at(i).endsWith(suffix)) records.removeAt(i);
    }
    records.prepend(entry);
    while (records.size() > 200) records.removeLast();
    writeRecords(QStringLiteral("history"), records);
}

void BrowserWindow::refreshHistoryMenu()
{
    auto *menu = qobject_cast<QMenu *>(sender());
    if (!menu) return;
    menu->clear();
    const QStringList records = readRecords(QStringLiteral("history"));
    for (const QString &record : records.mid(0, 25)) {
        const int tab = record.indexOf(QLatin1Char('\t'));
        if (tab < 0) continue;
        const QString title = record.left(tab);
        const QString url = record.mid(tab + 1);
        QAction *act = menu->addAction(title.isEmpty() ? url : title);
        act->setToolTip(url);
        connect(act, &QAction::triggered, this, [this, url] { openUrl(QUrl(url)); });
    }
    if (records.isEmpty()) menu->addAction(QStringLiteral("No history yet"))->setEnabled(false);
    menu->addSeparator();
    QAction *clear = menu->addAction(QStringLiteral("Clear history"));
    connect(clear, &QAction::triggered, this, [this] { writeRecords(QStringLiteral("history"), {}); });
}

void BrowserWindow::bookmarkCurrent()
{
    TabState *st = currentState();
    if (!st || !st->url.isValid() || st->url.isEmpty()) return;
    const QString title = sanitizeField(st->title.isEmpty() ? st->url.host() : st->title);
    const QString url = st->url.toString();
    const QString entry = title + QLatin1Char('\t') + url;
    QStringList records = readRecords(QStringLiteral("bookmarks"));
    bool found = false;
    for (int i = 0; i < records.size(); ++i) {
        if (records.at(i).endsWith(QLatin1Char('\t') + url)) {
            if (m_private) return;
            records.removeAt(i);
            found = true;
            break;
        }
    }
    if (!found) records.prepend(entry);
    writeRecords(QStringLiteral("bookmarks"), records);
    m_status->setText(found ? QStringLiteral("Bookmark removed") : QStringLiteral("Bookmark added"));
}

void BrowserWindow::refreshBookmarksMenu()
{
    auto *menu = qobject_cast<QMenu *>(sender());
    if (!menu) return;
    menu->clear();
    const QStringList records = readRecords(QStringLiteral("bookmarks"));
    for (const QString &record : records) {
        const int tab = record.indexOf(QLatin1Char('\t'));
        if (tab < 0) continue;
        const QString title = record.left(tab);
        const QString url = record.mid(tab + 1);
        QAction *act = menu->addAction(title.isEmpty() ? url : title);
        act->setToolTip(url);
        connect(act, &QAction::triggered, this, [this, url] { openUrl(QUrl(url)); });
    }
    if (records.isEmpty()) menu->addAction(QStringLiteral("No bookmarks yet"))->setEnabled(false);
}

void BrowserWindow::toggleShieldMenu()
{
    TabState *st = currentState();
    if (!st) return;
    const QString host = st->url.host();
    auto *menu = new QMenu(this);
    menu->setAttribute(Qt::WA_DeleteOnClose);
    QAction *count = menu->addAction(QStringLiteral("Blocked on this page: %1").arg(st->blocked));
    count->setEnabled(false);
    menu->addSeparator();
    QAction *site = menu->addAction(QStringLiteral("Block ads on %1").arg(host.isEmpty() ? QStringLiteral("this site") : host));
    site->setCheckable(true);
    site->setChecked(host.isEmpty() ? true : m_adblock->isSiteEnabled(host));
    site->setEnabled(!host.isEmpty());
    connect(site, &QAction::toggled, this, [this, host](bool on) {
        m_adblock->setSiteEnabled(host, on);
        if (auto *v = currentView()) v->reload();
        updateShield();
    });
    QAction *filterInfo = menu->addAction(QStringLiteral("Filters: EasyList + EasyPrivacy (%1 rules)").arg(m_adblock->ruleCount()));
    filterInfo->setEnabled(false);
    menu->popup(m_shield->mapToGlobal(QPoint(0, m_shield->height())));
}

void BrowserWindow::updateShield()
{
    TabState *st = currentState();
    if (!st) { m_shield->setText(QStringLiteral("Shield: 0")); return; }
    const bool enabled = st->url.host().isEmpty() || m_adblock->isSiteEnabled(st->url.host());
    m_shield->setText(enabled ? QStringLiteral("Shield: %1").arg(st->blocked) : QStringLiteral("Shield off"));
}

void BrowserWindow::showFindBar()
{
    m_findBar->show();
    m_findEdit->setFocus();
    m_findEdit->selectAll();
}

void BrowserWindow::findNext()
{
    m_findFlags = QWebEnginePage::FindFlags();
    if (auto *v = currentView()) v->findText(m_findEdit->text(), m_findFlags);
}

void BrowserWindow::findPrevious()
{
    m_findFlags = QWebEnginePage::FindBackward;
    if (auto *v = currentView()) v->findText(m_findEdit->text(), m_findFlags);
}

void BrowserWindow::zoomIn()
{
    if (auto *v = currentView()) v->setZoomFactor(qMin(3.0, v->zoomFactor() * 1.1));
}

void BrowserWindow::zoomOut()
{
    if (auto *v = currentView()) v->setZoomFactor(qMax(0.4, v->zoomFactor() / 1.1));
}

void BrowserWindow::zoomReset()
{
    if (auto *v = currentView()) v->setZoomFactor(1.0);
}

void BrowserWindow::toggleFullScreen()
{
    if (isFullScreen()) showNormal(); else showFullScreen();
}

void BrowserWindow::printToPdf()
{
    auto *v = currentView();
    if (!v) return;
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (dir.isEmpty() || !QDir(dir).exists()) dir = QDir::homePath();
    QString path = QFileDialog::getSaveFileName(this, QStringLiteral("Print to PDF"),
                                                QDir(dir).filePath(QStringLiteral("flux-page.pdf")),
                                                QStringLiteral("PDF files (*.pdf)"));
    if (path.isEmpty()) return;
    if (!path.endsWith(QStringLiteral(".pdf"), Qt::CaseInsensitive)) path += QStringLiteral(".pdf");
    m_status->setText(QStringLiteral("Saving PDF..."));
    v->page()->printToPdf(path);
}

void BrowserWindow::toggleKeyboard()
{
    QProcess::startDetached(QStringLiteral("flux-keyboard"), { QStringLiteral("toggle") });
}

void BrowserWindow::refreshDownloadsMenu()
{
    auto *menu = qobject_cast<QMenu *>(sender());
    if (!menu) return;
    menu->clear();
    const QStringList records = readRecords(QStringLiteral("downloads"));
    for (const QString &path : records.mid(0, 20)) {
        QAction *act = menu->addAction(QFileInfo(path).fileName());
        act->setToolTip(path);
        connect(act, &QAction::triggered, this, [path] { QDesktopServices::openUrl(QUrl::fromLocalFile(path)); });
    }
    if (records.isEmpty()) menu->addAction(QStringLiteral("No downloads yet"))->setEnabled(false);
    menu->addSeparator();
    QAction *folder = menu->addAction(QStringLiteral("Open Downloads folder"));
    connect(folder, &QAction::triggered, this, [] {
        QDesktopServices::openUrl(QUrl::fromLocalFile(QStandardPaths::writableLocation(QStandardPaths::DownloadLocation)));
    });
}

void BrowserWindow::addDownload(const QString &path)
{
    if (m_private) return;
    QStringList records = readRecords(QStringLiteral("downloads"));
    records.removeAll(path);
    records.prepend(path);
    while (records.size() > 20) records.removeLast();
    writeRecords(QStringLiteral("downloads"), records);
}

void BrowserWindow::handleDownload(QWebEngineDownloadRequest *download)
{
    if (!download) return;
    if (download->state() != QWebEngineDownloadRequest::DownloadRequested) return;
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
    if (dir.isEmpty()) dir = QDir::homePath();
    QDir().mkpath(dir);
    QString name = download->downloadFileName();
    if (name.isEmpty()) name = QFileInfo(download->downloadDirectory()).fileName();
    if (name.isEmpty()) name = QStringLiteral("download");
    // Always ask before saving a download, and never open it automatically.
    QMessageBox ask(this);
    ask.setIcon(QMessageBox::Warning);
    ask.setWindowTitle(QStringLiteral("Download file?"));
    ask.setText(QStringLiteral("Download \"%1\"?").arg(name));
    ask.setInformativeText(QStringLiteral("Source: %1\nIt will be saved to your Downloads folder and will NOT open automatically.")
                               .arg(download->url().toString()));
    QPushButton *yes = ask.addButton(QStringLiteral("Download"), QMessageBox::AcceptRole);
    ask.addButton(QStringLiteral("Cancel"), QMessageBox::RejectRole);
    ask.exec();
    if (ask.clickedButton() != yes) {
        download->cancel();
        m_status->setText(QStringLiteral("Download cancelled"));
        return;
    }
    download->setDownloadDirectory(dir);
    download->setDownloadFileName(name);
    const QString path = QDir(dir).filePath(name);
    addDownload(path);
    connect(download, &QWebEngineDownloadRequest::stateChanged, this,
            [this, download, path](QWebEngineDownloadRequest::DownloadState state) {
        if (state == QWebEngineDownloadRequest::DownloadCompleted) m_status->setText(QStringLiteral("Downloaded: %1").arg(path));
        else if (state == QWebEngineDownloadRequest::DownloadCancelled) m_status->setText(QStringLiteral("Download cancelled"));
        else if (state == QWebEngineDownloadRequest::DownloadInterrupted) m_status->setText(QStringLiteral("Download failed: %1").arg(download->interruptReasonString()));
    });
    download->accept();
    m_status->setText(QStringLiteral("Downloading: %1").arg(name));
}
