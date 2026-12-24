#include "redwindow.h"
#include "runner.h"
#include "store.h"
#include "toolspanel.h"

#include <QApplication>
#include <QCheckBox>
#include <QCloseEvent>
#include <QComboBox>
#include <QDateTime>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QFontDatabase>
#include <QFormLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPageSize>
#include <QPdfWriter>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QSplitter>
#include <QStandardPaths>
#include <QTabWidget>
#include <QTextBrowser>
#include <QTextCursor>
#include <QTextDocument>
#include <QTimer>
#include <QVBoxLayout>
#include <QWidget>
#include <QSignalBlocker>
#include <QCoreApplication>
#include <QFileDevice>
#include <QIODevice>
#include <QListWidgetItem>
#include <QVariant>
#include <unistd.h>

namespace flux::red {

static QString htmlEsc(const QString &s) { return s.toHtmlEscaped(); }

RedWindow::RedWindow(QWidget *parent) : QMainWindow(parent)
{
    setWindowTitle(QStringLiteral("Flux Red - authorised testing only"));
    resize(1360, 860);
    // Colours come from the shared Flux theme (flux::theme::apply).


    m_store = new Store();
    m_runner = new PtyRunner(this);

    auto *central = new QWidget(this);
    auto *rootLayout = new QVBoxLayout(central);
    rootLayout->setContentsMargins(10, 8, 10, 8);
    rootLayout->setSpacing(8);

    m_banner = new QLabel(QStringLiteral("Flux Red: use only on systems you own or have written permission to test."), central);
    m_banner->setStyleSheet(QStringLiteral("background:#3a1c20; color:#ffd9d6; border:1px solid #8a3b43; border-radius:6px; padding:8px; font-weight:600;"));
    rootLayout->addWidget(m_banner);

    auto *split = new QSplitter(Qt::Horizontal, central);
    rootLayout->addWidget(split, 1);

    // ── Left: launcher ─────────────────────────────────────────────────────
    auto *left = new QWidget(split);
    auto *leftLayout = new QVBoxLayout(left);
    leftLayout->setContentsMargins(0, 0, 6, 0);
    leftLayout->setSpacing(8);

    auto *launchBox = new QGroupBox(QStringLiteral("Tools"), left);
    auto *launchLayout = new QVBoxLayout(launchBox);
    m_category = new QComboBox(launchBox);
    m_category->addItems({QStringLiteral("All"), QStringLiteral("Scan"), QStringLiteral("Web"), QStringLiteral("Passwords"),
                          QStringLiteral("Wireless"), QStringLiteral("Capture"), QStringLiteral("Intercept"),
                          QStringLiteral("Exploit"), QStringLiteral("Recon"), QStringLiteral("Network"),
                          QStringLiteral("Forensics")});
    launchLayout->addWidget(m_category);
    m_tools = new QListWidget(launchBox);
    m_tools->setMinimumWidth(250);
    launchLayout->addWidget(m_tools, 1);
    m_toolInfo = new QLabel(launchBox);
    m_toolInfo->setWordWrap(true);
    launchLayout->addWidget(m_toolInfo);
    leftLayout->addWidget(launchBox, 1);

    auto *runBox = new QGroupBox(QStringLiteral("Run"), left);
    auto *runLayout = new QVBoxLayout(runBox);
    m_target = new QLineEdit(runBox);
    m_options = new QLineEdit(runBox);
    runLayout->addWidget(new QLabel(QStringLiteral("Target / file"), runBox));
    runLayout->addWidget(m_target);
    runLayout->addWidget(new QLabel(QStringLiteral("Options / wordlist"), runBox));
    runLayout->addWidget(m_options);
    m_risky = new QCheckBox(QStringLiteral("I own this system or have permission. Risky tool switch (resets each run)."), runBox);
    m_risky->setChecked(false);
    runLayout->addWidget(m_risky);
    auto *runRow = new QHBoxLayout();
    m_run = new QPushButton(QStringLiteral("Run"), runBox);
    m_stop = new QPushButton(QStringLiteral("Stop"), runBox);
    runRow->addWidget(m_run);
    runRow->addWidget(m_stop);
    runLayout->addLayout(runRow);
    m_fakeNet = new QPushButton(QStringLiteral("Fake network: off"), runBox);
    m_fakeNet->setCheckable(true);
    m_fakeNet->setChecked(false);
    runLayout->addWidget(m_fakeNet);
    auto *extraRow = new QHBoxLayout();
    m_keylogButton = new QPushButton(QStringLiteral("Keylogger test"), runBox);
    m_labButton = new QPushButton(QStringLiteral("Practice lab"), runBox);
    extraRow->addWidget(m_keylogButton);
    extraRow->addWidget(m_labButton);
    runLayout->addLayout(extraRow);
    auto *labGuide = new QPushButton(QStringLiteral("Lab guide"), runBox);
    runLayout->addWidget(labGuide);
    leftLayout->addWidget(runBox);

    // ── Centre: console tabs ───────────────────────────────────────────────
    auto *centre = new QWidget(split);
    auto *centreLayout = new QVBoxLayout(centre);
    centreLayout->setContentsMargins(0, 0, 0, 0);
    m_consoleTabs = new QTabWidget(centre);
    m_consoleTabs->setTabsClosable(true);
    centreLayout->addWidget(m_consoleTabs, 1);
    auto *consoleRow = new QHBoxLayout();
    auto *clearConsole = new QPushButton(QStringLiteral("Clear this console"), centre);
    consoleRow->addStretch(1);
    consoleRow->addWidget(clearConsole);
    centreLayout->addLayout(consoleRow);

    // ── Right: findings, scope, evidence, reports, audit ───────────────────
    auto *right = new QTabWidget(split);
    right->setMinimumWidth(360);

    auto *findingsTab = new QWidget(right);
    auto *fl = new QVBoxLayout(findingsTab);
    m_findingTitle = new QLineEdit(findingsTab);
    m_findingTitle->setPlaceholderText(QStringLiteral("Finding title"));
    m_findingSeverity = new QComboBox(findingsTab);
    m_findingSeverity->addItems({QStringLiteral("Info"), QStringLiteral("Low"), QStringLiteral("Medium"), QStringLiteral("High"), QStringLiteral("Critical")});
    m_findingTarget = new QLineEdit(findingsTab);
    m_findingTarget->setPlaceholderText(QStringLiteral("Target"));
    m_findingNotes = new QLineEdit(findingsTab);
    m_findingNotes->setPlaceholderText(QStringLiteral("Notes and fix"));
    auto *addFindingButton = new QPushButton(QStringLiteral("Add finding from this run"), findingsTab);
    m_findingList = new QListWidget(findingsTab);
    auto *delFinding = new QPushButton(QStringLiteral("Delete selected finding"), findingsTab);
    fl->addWidget(m_findingTitle);
    fl->addWidget(m_findingSeverity);
    fl->addWidget(m_findingTarget);
    fl->addWidget(m_findingNotes);
    fl->addWidget(addFindingButton);
    fl->addWidget(m_findingList, 1);
    fl->addWidget(delFinding);
    right->addTab(findingsTab, QStringLiteral("Findings"));

    auto *scopeTab = new QWidget(right);
    auto *sl = new QVBoxLayout(scopeTab);
    m_scopeProgram = new QLineEdit(scopeTab);
    m_scopeProgram->setPlaceholderText(QStringLiteral("Program or client"));
    m_scopeAsset = new QLineEdit(scopeTab);
    m_scopeAsset->setPlaceholderText(QStringLiteral("Asset: host, domain or IP"));
    m_scopeRules = new QLineEdit(scopeTab);
    m_scopeRules->setPlaceholderText(QStringLiteral("Rules and limits"));
    m_scopeIn = new QCheckBox(QStringLiteral("In scope"), scopeTab);
    m_scopeIn->setChecked(true);
    auto *addScopeButton = new QPushButton(QStringLiteral("Add scope entry"), scopeTab);
    m_scopeList = new QListWidget(scopeTab);
    auto *delScope = new QPushButton(QStringLiteral("Delete selected scope entry"), scopeTab);
    sl->addWidget(m_scopeProgram);
    sl->addWidget(m_scopeAsset);
    sl->addWidget(m_scopeRules);
    sl->addWidget(m_scopeIn);
    sl->addWidget(addScopeButton);
    sl->addWidget(m_scopeList, 1);
    sl->addWidget(delScope);
    right->addTab(scopeTab, QStringLiteral("Scope"));

    auto *evidenceTab = new QWidget(right);
    auto *el = new QVBoxLayout(evidenceTab);
    auto *addEvidenceButton = new QPushButton(QStringLiteral("Add evidence file (SHA-256 kept)"), evidenceTab);
    m_evidenceList = new QListWidget(evidenceTab);
    el->addWidget(addEvidenceButton);
    el->addWidget(m_evidenceList, 1);
    right->addTab(evidenceTab, QStringLiteral("Evidence"));

    auto *reportTab = new QWidget(right);
    auto *rl = new QVBoxLayout(reportTab);
    auto *reportInfo = new QLabel(QStringLiteral("The report uses findings, scope, evidence and recent runs. Preview it before saving."), reportTab);
    reportInfo->setWordWrap(true);
    auto *previewButton = new QPushButton(QStringLiteral("Preview report"), reportTab);
    auto *pdfButton = new QPushButton(QStringLiteral("Export clean PDF"), reportTab);
    auto *draftButton = new QPushButton(QStringLiteral("Preview bug bounty draft"), reportTab);
    rl->addWidget(reportInfo);
    rl->addWidget(previewButton);
    rl->addWidget(pdfButton);
    rl->addWidget(draftButton);
    rl->addStretch(1);
    right->addTab(reportTab, QStringLiteral("Report"));

    auto *toolsTab = new QWidget(right);
    auto *tl = new QVBoxLayout(toolsTab);
    QVector<flux::tools::Entry> redEntries = {
        {QStringLiteral("1. Scope sheet (check target)"), {QStringLiteral("scope"), QStringLiteral("check")}, QStringLiteral("Extra: TARGET. Every active scan checks scope first.")},
        {QStringLiteral("1b. Scope sheet (add asset)"), {QStringLiteral("scope"), QStringLiteral("add")}, QStringLiteral("Extra: example.com [--program NAME] [--out]")},
        {QStringLiteral("2. Domain profile"), {QStringLiteral("domain-profile")}, QStringLiteral("Extra: domain")},
        {QStringLiteral("3. Subdomain finder"), {QStringLiteral("subdomains")}, QStringLiteral("Extra: domain [--brute --wordlist FILE] [--json] [--out FILE]")},
        {QStringLiteral("4. Port and service scan"), {QStringLiteral("portscan")}, QStringLiteral("Extra: host [--ports 1-1024]")},
        {QStringLiteral("5. Email breach check"), {QStringLiteral("breach-check")}, QStringLiteral("Extra: your own email. No password is sent.")},
        {QStringLiteral("6. Google dork builder"), {QStringLiteral("dork")}, QStringLiteral("Extra: domain --terms pdf,login")},
        {QStringLiteral("7. Web health check"), {QStringLiteral("webhealth")}, QStringLiteral("Extra: https://your-site")},
        {QStringLiteral("10. Form tester"), {QStringLiteral("formtest")}, QStringLiteral("Extra: https://your-site/form")},
        {QStringLiteral("11. CORS and API checker"), {QStringLiteral("corscheck")}, QStringLiteral("Extra: https://your-site/api")},
        {QStringLiteral("12. Saved findings"), {QStringLiteral("findings"), QStringLiteral("list")}, QStringLiteral("Extra: --target NAME, or add --title T --target X --severity High")},
        {QStringLiteral("13. Password auditor"), {QStringLiteral("password-audit"), QStringLiteral("--password")}, QStringLiteral("Extra: the password after --password. Never stored.")},
        {QStringLiteral("14. Offline hash checker"), {QStringLiteral("hash-crack")}, QStringLiteral("Extra: HASH --wordlist FILE")},
        {QStringLiteral("15. Wordlist builder"), {QStringLiteral("wordlist")}, QStringLiteral("Extra: https://owned-site --out list.txt")},
        {QStringLiteral("16. Passphrase maker"), {QStringLiteral("passphrase")}, QStringLiteral("Extra: --words 5 --number")},
        {QStringLiteral("17. Account hygiene test"), {QStringLiteral("hygiene")}, QStringLiteral("Extra: check ACCOUNT --twofa yes --recovery yes")},
        {QStringLiteral("18. LAN inventory"), {QStringLiteral("lan-inventory")}, QStringLiteral("Lists local devices from ARP and neighbours.")},
        {QStringLiteral("19. Packet capture"), {QStringLiteral("packet-capture")}, QStringLiteral("Extra: IFACE --filter \"tcp port 80\" --count 20")},
        {QStringLiteral("20. Wi-Fi audit"), {QStringLiteral("wifi-audit")}, QStringLiteral("Extra: optional interface name")},
        {QStringLiteral("21. DNS leak test"), {QStringLiteral("dns-leak")}, QStringLiteral("Shows the DNS servers your traffic uses.")},
        {QStringLiteral("22. Firewall watch"), {QStringLiteral("firewall-watch")}, QStringLiteral("Extra: baseline (save first) or check")},
        {QStringLiteral("28. Report builder"), {QStringLiteral("report")}, QStringLiteral("Extra: TARGET --out report.pdf")},
        {QStringLiteral("32. VPN and Tor check"), {QStringLiteral("vpn-tor")}, QStringLiteral("Shows VPN interfaces, Tor proxy and DNS.")},
        {QStringLiteral("33. Email header reader"), {QStringLiteral("email-header")}, QStringLiteral("Extra: path to .eml file, or - for stdin")},
    };
    auto *redPanel = new flux::tools::Panel(QStringLiteral("/usr/local/bin/flux-red-tools"), redEntries, toolsTab);
    tl->addWidget(redPanel, 1);
    right->addTab(toolsTab, QStringLiteral("Tools"));

    auto *auditTab = new QWidget(right);
    auto *al = new QVBoxLayout(auditTab);
    m_audit = new QPlainTextEdit(auditTab);
    m_audit->setReadOnly(true);
    m_audit->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
    al->addWidget(m_audit);
    right->addTab(auditTab, QStringLiteral("Run log"));

    split->addWidget(left);
    split->addWidget(centre);
    split->addWidget(right);
    split->setStretchFactor(0, 0);
    split->setStretchFactor(1, 1);
    split->setStretchFactor(2, 0);
    split->setSizes({310, 660, 380});
    setCentralWidget(central);

    connect(m_category, &QComboBox::currentTextChanged, this, &RedWindow::filterTools);
    connect(m_tools, &QListWidget::currentRowChanged, this, &RedWindow::toolChanged);
    connect(m_run, &QPushButton::clicked, this, &RedWindow::runTool);
    connect(m_stop, &QPushButton::clicked, this, &RedWindow::stopTool);
    connect(m_fakeNet, &QPushButton::toggled, this, &RedWindow::toggleFakeNetwork);
    connect(m_keylogButton, &QPushButton::clicked, this, &RedWindow::startKeylogger);
    connect(m_labButton, &QPushButton::clicked, this, &RedWindow::startLab);
    connect(labGuide, &QPushButton::clicked, this, &RedWindow::showLabGuide);
    connect(addFindingButton, &QPushButton::clicked, this, &RedWindow::addFinding);
    connect(delFinding, &QPushButton::clicked, this, &RedWindow::deleteFinding);
    connect(addScopeButton, &QPushButton::clicked, this, &RedWindow::addScope);
    connect(delScope, &QPushButton::clicked, this, &RedWindow::deleteScope);
    connect(addEvidenceButton, &QPushButton::clicked, this, &RedWindow::addEvidence);
    connect(previewButton, &QPushButton::clicked, this, &RedWindow::previewReport);
    connect(pdfButton, &QPushButton::clicked, this, &RedWindow::exportReport);
    connect(draftButton, &QPushButton::clicked, this, [this] {
        QDialog dlg(this);
        dlg.setWindowTitle(QStringLiteral("Bug bounty draft"));
        dlg.resize(820, 640);
        auto *lay = new QVBoxLayout(&dlg);
        auto *view = new QTextBrowser(&dlg);
        view->setHtml(reportHtml(true));
        lay->addWidget(view);
        auto *bb = new QDialogButtonBox(QDialogButtonBox::Close, &dlg);
        connect(bb, &QDialogButtonBox::rejected, &dlg, &QDialog::reject);
        lay->addWidget(bb);
        dlg.exec();
    });
    connect(m_consoleTabs, &QTabWidget::tabCloseRequested, this, [this](int idx) {
        if (m_consoleTabs->count() <= 1) return;
        QWidget *w = m_consoleTabs->widget(idx);
        if (m_running && m_console && m_console->property("runPage").value<QWidget *>() == w) return;
        m_consoleTabs->removeTab(idx);
        if (m_console && m_console->property("runPage").value<QWidget *>() == w) {
            m_console = nullptr;
            if (m_consoleTabs->count() > 0) {
                QWidget *next = m_consoleTabs->currentWidget();
                m_console = next ? next->findChild<QPlainTextEdit *>() : nullptr;
            }
        }
        if (w) w->deleteLater();
    });
    connect(clearConsole, &QPushButton::clicked, this, [this] {
        QWidget *current = m_consoleTabs->currentWidget();
        QPlainTextEdit *console = current ? current->findChild<QPlainTextEdit *>() : nullptr;
        if (!console) console = m_console;
        if (console) console->clear();
    });
    connect(m_runner, &PtyRunner::output, this, &RedWindow::onOutput);
    connect(m_runner, &PtyRunner::finished, this, &RedWindow::onFinished);

    m_contextTimer = new QTimer(this);
    m_contextTimer->setInterval(500);
    connect(m_contextTimer, &QTimer::timeout, this, &RedWindow::writeContext);
    m_contextTimer->start();

    filterTools();
    refreshFindings();
    refreshScopes();
    refreshEvidence();
    refreshAudit();
    updateControls();
}

RedWindow::~RedWindow()
{
    if (m_runner->isRunning()) m_runner->terminate();
    delete m_store;
}

void RedWindow::closeEvent(QCloseEvent *event)
{
    if (m_runner->isRunning()) m_runner->terminate();
    if (m_fakeNetwork) {
        QProcess::execute(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-red-netns"), QStringLiteral("down")});
        m_fakeNetwork = false;
    }
    event->accept();
}

QVector<const Tool *> RedWindow::filteredTools() const
{
    QVector<const Tool *> out;
    const QString cat = m_category ? m_category->currentText() : QStringLiteral("All");
    for (const Tool &t : catalog())
        if (cat == QStringLiteral("All") || t.category == cat) out.append(&t);
    return out;
}

const Tool *RedWindow::currentTool() const
{
    const QListWidgetItem *item = m_tools ? m_tools->currentItem() : nullptr;
    if (!item) return nullptr;
    const int idx = item->data(Qt::UserRole).toInt();
    return idx >= 0 && idx < catalog().size() ? &catalog().at(idx) : nullptr;
}

void RedWindow::filterTools()
{
    const QString keep = currentTool() ? currentTool()->id : QString();
    m_tools->clear();
    const QVector<const Tool *> list = filteredTools();
    const QVector<Tool> &all = catalog();
    int select = 0;
    for (const Tool *t : list) {
        const int idx = int(t - all.constData());
        const QString missing = QStandardPaths::findExecutable(t->binary).isEmpty() ? QStringLiteral("  [missing]") : QString();
        auto *item = new QListWidgetItem(t->name + missing, m_tools);
        item->setData(Qt::UserRole, idx);
        item->setToolTip(t->summary);
        if (t->id == keep) select = m_tools->count() - 1;
    }
    if (m_tools->count() > 0) m_tools->setCurrentRow(select);
    else toolChanged();
}

void RedWindow::toolChanged()
{
    const Tool *t = currentTool();
    if (!t) {
        m_toolInfo->setText(QStringLiteral("No tool selected."));
        updateControls();
        return;
    }
    QString info = t->summary;
    info += QStringLiteral("\nBinary: %1").arg(t->binary);
    if (t->risky) info += QStringLiteral("\nRisky tool: needs a fresh on switch each run.");
    if (t->needsRoot) info += QStringLiteral("\nAsks for admin with polkit.");
    if (t->ownWindow) info += QStringLiteral("\nOpens its own GUI window.");
    if (m_fakeNetwork && t->category == QStringLiteral("Wireless")) info += QStringLiteral("\nWi-Fi radio tools cannot use the fake network.");
    const QString missing = QStandardPaths::findExecutable(t->binary).isEmpty() ? QStringLiteral("\nNot installed.") : QString();
    m_toolInfo->setText(info + missing);
    m_target->setPlaceholderText(t->targetLabel.isEmpty() ? QStringLiteral("Not used by this tool") : t->targetLabel);
    m_options->setPlaceholderText(t->optionsLabel.isEmpty() ? QStringLiteral("Not used by this tool") : t->optionsLabel);
    m_target->setEnabled(!t->targetLabel.isEmpty());
    m_options->setEnabled(!t->optionsLabel.isEmpty());
    updateControls();
}

void RedWindow::updateControls()
{
    const Tool *t = currentTool();
    m_run->setEnabled(!m_running && t);
    m_stop->setEnabled(m_running);
    m_keylogButton->setEnabled(!m_running);
    m_tools->setEnabled(!m_running);
    m_fakeNet->setEnabled(!m_running);
    m_risky->setEnabled(!m_running && t && t->risky);
}

QString RedWindow::installMessage(const Tool &tool) const
{
    if (tool.optional)
        return QStringLiteral("%1 is optional. Install it with: sudo flux install-group hacking").arg(tool.name);
    return QStringLiteral("%1 (%2) is not installed in this image. Reinstall flux-red or the hacking tools.").arg(tool.name, tool.binary);
}

void RedWindow::runTool()
{
    const Tool *t = currentTool();
    if (!t || m_running) return;
    if (t->needsRoot && t->ownWindow) { /* no such tool */ }
    if (QStandardPaths::findExecutable(t->binary).isEmpty()) {
        QMessageBox::information(this, QStringLiteral("Tool missing"), installMessage(*t));
        return;
    }
    const QString target = m_target->text().trimmed();
    const QString options = m_options->text().trimmed();
    if (!t->targetLabel.isEmpty() && target.isEmpty() && t->argTemplate.join(QLatin1Char(' ')).contains(QStringLiteral("{target}"))) {
        QMessageBox::warning(this, QStringLiteral("Target needed"), QStringLiteral("Enter a target: %1").arg(t->targetLabel));
        return;
    }
    if (!t->optionsLabel.isEmpty() && options.isEmpty() && t->argTemplate.contains(QStringLiteral("{options}"))) {
        QMessageBox::warning(this, QStringLiteral("Options needed"), QStringLiteral("Enter: %1").arg(t->optionsLabel));
        return;
    }
    if (target.contains(QLatin1Char(' '))) {
        QMessageBox::warning(this, QStringLiteral("Target"), QStringLiteral("The target must be one value with no spaces. Put extra flags in Options."));
        return;
    }
    if (!m_store->scopeAllows(target)) {
        const auto answer = QMessageBox::warning(this, QStringLiteral("Out of scope"),
            QStringLiteral("The scope list says this target is out of scope:\n\n%1\n\nRun anyway and write a reason to the audit log?").arg(target),
            QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
        if (answer != QMessageBox::Yes) {
            m_store->audit(QStringLiteral("matt"), QStringLiteral("scope-block"), t->id + QStringLiteral(" ") + target);
            refreshAudit();
            return;
        }
        m_store->audit(QStringLiteral("matt"), QStringLiteral("scope-override"), t->id + QStringLiteral(" ") + target);
    }
    if (t->risky) {
        if (!m_risky->isChecked()) {
            QMessageBox::warning(this, QStringLiteral("Risky tool"),
                QStringLiteral("This is a risky tool. Tick the fresh on switch for this run before starting it."));
            return;
        }
        m_risky->setChecked(false);
    }
    if (t->id == QStringLiteral("aircrack") || t->id == QStringLiteral("wifite")) {
        const auto answer = QMessageBox::warning(this, QStringLiteral("Wi-Fi audit"),
            QStringLiteral("Monitor mode can drop Wi-Fi. Only use this on your own router. Flux will try to restore the Wi-Fi connection when the tool closes.\n\nContinue?"),
            QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
        if (answer != QMessageBox::Yes) return;
    }
    if (m_fakeNetwork && t->category == QStringLiteral("Wireless")) {
        QMessageBox::warning(this, QStringLiteral("Fake network"),
            QStringLiteral("Wi-Fi radio tools cannot run in the fake network. Turn the fake network off first."));
        return;
    }

    const QStringList toolArgs = buildArgs(*t, target, options);
    if (t->ownWindow) {
        m_store->audit(QStringLiteral("matt"), QStringLiteral("launch"), t->id + QStringLiteral(" ") + toolArgs.join(QLatin1Char(' ')));
        refreshAudit();
        if (!QProcess::startDetached(t->binary, toolArgs)) {
            QMessageBox::warning(this, QStringLiteral("Launch failed"), installMessage(*t));
        }
        return;
    }

    const QString uid = QString::number(static_cast<qulonglong>(::getuid()));
    QString program;
    QStringList args;
    if (m_fakeNetwork) {
        program = QStringLiteral("pkexec");
        if (t->needsRoot) {
            args << QStringLiteral("/usr/local/bin/flux-red-netns") << QStringLiteral("exec") << uid << t->binary << toolArgs;
        } else {
            args << QStringLiteral("/usr/local/bin/flux-red-netns") << QStringLiteral("exec") << uid
                 << QStringLiteral("/usr/local/bin/flux-red-sandbox") << QStringLiteral("nonet") << t->binary << toolArgs;
        }
    } else if (t->needsRoot) {
        program = QStringLiteral("pkexec");
        args << QStringLiteral("/usr/local/bin/flux-red-priv") << t->binary << toolArgs;
    } else {
        program = QStringLiteral("/usr/local/bin/flux-red-sandbox");
        args << sandboxMode(*t, false) << t->binary << toolArgs;
    }
    const QString display = t->id + QStringLiteral(": ") + t->binary + QLatin1Char(' ') + toolArgs.join(QLatin1Char(' '));
    startCommand(program, args, t->id, display, t->risky);
}

void RedWindow::startCommand(const QString &program, const QStringList &args, const QString &toolId,
                             const QString &display, bool risky, const QString &workdir)
{
    m_console = new QPlainTextEdit(m_consoleTabs);
    m_console->setReadOnly(true);
    m_console->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
    m_console->setStyleSheet(QStringLiteral("background:#080c10; color:#d7e2ea; border:1px solid #26323c; font-size:13px;"));
    auto *page = new QWidget(m_consoleTabs);
    auto *lay = new QVBoxLayout(page);
    lay->setContentsMargins(0, 0, 0, 0);
    m_console->setParent(page);
    lay->addWidget(m_console);
    const int idx = m_consoleTabs->addTab(page, toolId);
    m_consoleTabs->setCurrentIndex(idx);
    m_console->setProperty("runPage", QVariant::fromValue<QWidget *>(page));

    m_runId = m_store->startRun(toolId, display);
    if (risky) m_store->audit(QStringLiteral("matt"), QStringLiteral("risky-on"), display);
    m_store->audit(QStringLiteral("matt"), QStringLiteral("launch"), display);
    refreshAudit();
    m_running = true;
    updateControls();
    if (!m_runner->start(program, args, workdir)) {
        // finished() is emitted synchronously on failure before m_running is set in some builds.
        if (m_running) onFinished(127, QStringLiteral("failed"));
    }
}

void RedWindow::stopTool()
{
    if (!m_running) return;
    m_store->audit(QStringLiteral("matt"), QStringLiteral("stop"), QStringLiteral("run %1").arg(m_runId));
    m_runner->terminate();
}

void RedWindow::onOutput(const QString &text)
{
    if (text.isEmpty()) return;
    appendConsole(text);
    m_store->appendOutput(m_runId, text);
}

void RedWindow::appendConsole(const QString &text)
{
    if (!m_console) return;
    QTextCursor c(m_console->document());
    c.movePosition(QTextCursor::End);
    c.insertText(text);
    m_console->setTextCursor(c);
    m_console->ensureCursorVisible();
}

QString RedWindow::consoleText() const
{
    return m_console ? m_console->toPlainText() : QString();
}

void RedWindow::onFinished(int exitCode, const QString &status)
{
    if (!m_running) return;
    m_running = false;
    m_store->finishRun(m_runId, exitCode, status);
    m_store->audit(QStringLiteral("system"), QStringLiteral("finish"), QStringLiteral("run %1 status=%2 exit=%3").arg(m_runId).arg(status).arg(exitCode));
    appendConsole(QStringLiteral("\n[%1: exit %2]\n").arg(status).arg(exitCode));
    if (m_keylogger) {
        m_keylogger = false;
        m_banner->setText(QStringLiteral("Flux Red: use only on systems you own or have written permission to test."));
        m_banner->setStyleSheet(QStringLiteral("background:#3a1c20; color:#ffd9d6; border:1px solid #8a3b43; border-radius:6px; padding:8px; font-weight:600;"));
    }
    if (m_console) {
        QWidget *page = m_console->property("runPage").value<QWidget *>();
        const int idx = page ? m_consoleTabs->indexOf(page) : -1;
        if (idx >= 0) m_consoleTabs->setTabText(idx, QStringLiteral("run %1 [%2]").arg(m_runId).arg(status));
    }
    refreshAudit();
    refreshFindings();
    updateControls();
    writeContext();
}

void RedWindow::toggleFakeNetwork(bool on)
{
    if (m_running) { m_fakeNet->setChecked(false); return; }
    if (on) {
        QProcess p;
        p.start(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-red-netns"), QStringLiteral("up")});
        p.waitForFinished(30000);
        if (p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) {
            QMessageBox::warning(this, QStringLiteral("Fake network"),
                QStringLiteral("Could not start the fake network. It needs admin approval and the ip command.\n\n%1")
                    .arg(QString::fromUtf8(p.readAllStandardError())));
            QSignalBlocker blocker(m_fakeNet);
            m_fakeNet->setChecked(false);
            m_fakeNetwork = false;
            m_fakeNet->setText(QStringLiteral("Fake network: off"));
            return;
        }
        m_fakeNetwork = true;
        m_fakeNet->setText(QStringLiteral("Fake network: ON (no LAN/WAN route)"));
        m_banner->setText(QStringLiteral("FAKE NETWORK ON: tools run inside an isolated network namespace. Real LAN and WAN are not reachable."));
        m_store->audit(QStringLiteral("matt"), QStringLiteral("fake-network-on"), QStringLiteral("isolated network namespace"));
    } else {
        QProcess p;
        p.start(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-red-netns"), QStringLiteral("down")});
        p.waitForFinished(20000);
        m_fakeNetwork = false;
        m_fakeNet->setText(QStringLiteral("Fake network: off"));
        m_banner->setText(QStringLiteral("Flux Red: use only on systems you own or have written permission to test."));
        m_banner->setStyleSheet(QStringLiteral("background:#3a1c20; color:#ffd9d6; border:1px solid #8a3b43; border-radius:6px; padding:8px; font-weight:600;"));
        m_store->audit(QStringLiteral("matt"), QStringLiteral("fake-network-off"), QString());
    }
    refreshAudit();
    toolChanged();
}

void RedWindow::startKeylogger()
{
    if (m_running) return;
    if (!m_risky->isChecked()) {
        QMessageBox::warning(this, QStringLiteral("Keylogger test"),
            QStringLiteral("Keylogger test is off. Tick the fresh on switch first, then press Keylogger test."));
        return;
    }
    QProcess list;
    list.start(QStringLiteral("/usr/local/bin/flux-red-keylogger"), {QStringLiteral("list")});
    list.waitForFinished(5000);
    const QString out = QString::fromUtf8(list.readAllStandardOutput()).trimmed();
    if (out.isEmpty()) {
        QMessageBox::warning(this, QStringLiteral("Keylogger test"), QStringLiteral("No keyboards were found, or the helper is missing."));
        return;
    }
    bool ok = false;
    const QString choice = QInputDialog::getItem(this, QStringLiteral("Keylogger test - own device only"),
        QStringLiteral("Pick one keyboard Matt owns.\nLinux cannot tell a password field from any other field on a raw device.\nEvery key on this keyboard is recorded until Stop or 10 minutes.\nDo not use it near passwords, banking or private messages."),
        out.split(QLatin1Char('\n'), Qt::SkipEmptyParts), 0, false, &ok);
    if (!ok || choice.isEmpty()) return;
    const QString dev = choice.section(QLatin1Char(' '), 0, 0);
    const auto confirm = QMessageBox::warning(this, QStringLiteral("Keylogger test ON"),
        QStringLiteral("Start recording every key from this owned keyboard now?\n\n%1\n\nThe switch resets after this test. Stop ends it at once.").arg(choice),
        QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
    if (confirm != QMessageBox::Yes) return;

    m_risky->setChecked(false);
    m_keylogger = true;
    m_banner->setText(QStringLiteral("KEYLOGGER TEST ON: recording every key on %1 (owned device, 10 minute limit). Press Stop to end.").arg(dev));
    m_banner->setStyleSheet(QStringLiteral("background:#7a1f27; color:#ffffff; border:2px solid #ff8b94; border-radius:6px; padding:10px; font-weight:700;"));
    startCommand(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-red-keylogger"), QStringLiteral("start"), dev},
                 QStringLiteral("keylogger-test"), QStringLiteral("keylogger-test: %1").arg(dev), true);
    if (!m_running) {
        m_keylogger = false;
        m_banner->setText(QStringLiteral("Flux Red: use only on systems you own or have written permission to test."));
    }
}

void RedWindow::startLab()
{
    QProcess p;
    p.startDetached(QStringLiteral("/usr/local/bin/flux-red-lab"), {QStringLiteral("up")});
    showLabGuide();
    m_store->audit(QStringLiteral("matt"), QStringLiteral("lab-start"), QStringLiteral("practice lab"));
    refreshAudit();
}

void RedWindow::showLabGuide()
{
    QString guide;
    QFile f(QStringLiteral("/usr/share/flux/red/lab/GUIDE.txt"));
    if (f.open(QIODevice::ReadOnly)) guide = QString::fromUtf8(f.readAll());
    if (guide.isEmpty())
        guide = QStringLiteral("Practice lab\n\nStart the lab, then use only these loopback targets:\n  Web:  http://127.0.0.1:18080\n  SSH:  127.0.0.1 port 12222 (user lab, password lab)\n  API:  http://127.0.0.1:18081\n\n1. Scan 127.0.0.1 with nmap.\n2. Find the web login flaw in sqlmap or ZAP.\n3. Test the weak SSH login with hydra on 127.0.0.1 port 12222.\n4. Crack the sample hash with john.\n5. Add findings, then export a PDF report.\n\nStop the lab when done. Nothing here reaches the LAN or internet.");
    QDialog dlg(this);
    dlg.setWindowTitle(QStringLiteral("Practice lab guide"));
    dlg.resize(720, 560);
    auto *lay = new QVBoxLayout(&dlg);
    auto *view = new QTextBrowser(&dlg);
    view->setPlainText(guide);
    lay->addWidget(view);
    auto *bb = new QDialogButtonBox(QDialogButtonBox::Close, &dlg);
    connect(bb, &QDialogButtonBox::rejected, &dlg, &QDialog::reject);
    lay->addWidget(bb);
    dlg.exec();
}

void RedWindow::addFinding()
{
    const QString title = m_findingTitle->text().trimmed();
    if (title.isEmpty()) {
        QMessageBox::information(this, QStringLiteral("Finding"), QStringLiteral("Enter a finding title first."));
        return;
    }
    const QString target = m_findingTarget->text().trimmed();
    m_store->addFinding(title, m_findingSeverity->currentText(), target, consoleText().right(4000), m_findingNotes->text().trimmed());
    m_store->audit(QStringLiteral("matt"), QStringLiteral("finding-add"), title);
    m_findingTitle->clear();
    m_findingNotes->clear();
    refreshFindings();
    refreshAudit();
}

void RedWindow::deleteFinding()
{
    const QListWidgetItem *item = m_findingList->currentItem();
    if (!item) return;
    m_store->deleteFinding(item->data(Qt::UserRole).toLongLong());
    refreshFindings();
}

void RedWindow::refreshFindings()
{
    m_findingList->clear();
    for (const Finding &f : m_store->findings()) {
        auto *item = new QListWidgetItem(QStringLiteral("[%1] %2 - %3").arg(f.severity, f.title, f.target), m_findingList);
        item->setData(Qt::UserRole, f.id);
        item->setToolTip(f.notes);
    }
}

void RedWindow::addScope()
{
    const QString asset = m_scopeAsset->text().trimmed();
    if (asset.isEmpty()) {
        QMessageBox::information(this, QStringLiteral("Scope"), QStringLiteral("Enter an asset: a host, domain or IP."));
        return;
    }
    m_store->addScope(m_scopeProgram->text().trimmed(), asset, m_scopeRules->text().trimmed(), QString(), m_scopeIn->isChecked());
    m_store->audit(QStringLiteral("matt"), QStringLiteral("scope-add"), asset + (m_scopeIn->isChecked() ? QStringLiteral(" in") : QStringLiteral(" out")));
    m_scopeAsset->clear();
    refreshScopes();
    refreshAudit();
}

void RedWindow::deleteScope()
{
    const QListWidgetItem *item = m_scopeList->currentItem();
    if (!item) return;
    m_store->deleteScope(item->data(Qt::UserRole).toLongLong());
    refreshScopes();
}

void RedWindow::refreshScopes()
{
    m_scopeList->clear();
    for (const ScopeEntry &s : m_store->scopes()) {
        auto *item = new QListWidgetItem(QStringLiteral("[%1] %2 - %3 (%4)")
            .arg(s.inScope ? QStringLiteral("IN") : QStringLiteral("OUT"), s.program, s.asset, s.rules), m_scopeList);
        item->setData(Qt::UserRole, s.id);
    }
}

void RedWindow::addEvidence()
{
    const QString path = QFileDialog::getOpenFileName(this, QStringLiteral("Add evidence file"), QDir::homePath());
    if (path.isEmpty()) return;
    if (m_store->addEvidence(path, QString()) <= 0) {
        QMessageBox::warning(this, QStringLiteral("Evidence"), QStringLiteral("Could not read that file."));
        return;
    }
    m_store->audit(QStringLiteral("matt"), QStringLiteral("evidence-add"), QFileInfo(path).fileName());
    refreshEvidence();
    refreshAudit();
}

void RedWindow::refreshEvidence()
{
    m_evidenceList->clear();
    m_evidenceList->addItems(m_store->evidenceList());
}

void RedWindow::refreshAudit()
{
    m_audit->setPlainText(m_store->auditTail(100).join(QLatin1Char('\n')));
}

QString RedWindow::reportHtml(bool draft) const
{
    const QVector<Finding> findings = m_store->findings();
    const QVector<ScopeEntry> scopes = m_store->scopes();
    QString h;
    h += QStringLiteral("<!doctype html><html><head><meta charset=\"utf-8\"><style>"
                        "body{font-family:DejaVu Sans,sans-serif;color:#17202a;font-size:10.5pt;line-height:1.45}"
                        "h1{color:#7a1f2b;margin-bottom:2px}h2{color:#31424f;border-bottom:1px solid #ccd5dc;padding-bottom:2px;margin-top:20px}"
                        "table{border-collapse:collapse;width:100%;margin:6px 0}td,th{border:1px solid #b8c2ca;padding:6px;text-align:left;vertical-align:top}"
                        "th{background:#eef2f5}.meta{color:#52606d}.box{background:#f4f6f8;border:1px solid #cfd7de;padding:8px;margin:6px 0}"
                        "pre{white-space:pre-wrap;font-family:DejaVu Sans Mono,monospace;font-size:8.5pt;background:#f4f6f8;padding:8px;border:1px solid #cfd7de}"
                        "</style></head><body>");
    h += QStringLiteral("<h1>%1</h1>").arg(draft ? QStringLiteral("Bug Bounty Report Draft") : QStringLiteral("Security Assessment Report"));
    h += QStringLiteral("<div class=\"meta\">Flux Red report - generated %1 - authorised testing only</div>").arg(QDateTime::currentDateTime().toString(Qt::ISODate));
    h += QStringLiteral("<h2>Scope</h2>");
    if (scopes.isEmpty()) h += QStringLiteral("<div class=\"box\">No scope was recorded. Add the program, assets and rules before sending this report.</div>");
    else {
        h += QStringLiteral("<table><tr><th>Program</th><th>Asset</th><th>In scope</th><th>Rules / notes</th></tr>");
        for (const ScopeEntry &s : scopes)
            h += QStringLiteral("<tr><td>%1</td><td>%2</td><td>%3</td><td>%4</td></tr>")
                     .arg(htmlEsc(s.program), htmlEsc(s.asset), s.inScope ? QStringLiteral("Yes") : QStringLiteral("No"), htmlEsc(s.rules));
        h += QStringLiteral("</table>");
    }
    int inScopeCount = 0;
    for (const ScopeEntry &s : scopes)
        if (s.inScope) ++inScopeCount;
    h += QStringLiteral("<h2>Summary</h2><div class=\"box\">%1 finding(s) recorded. %2 in-scope asset(s).</div>")
             .arg(findings.size()).arg(inScopeCount);
    h += QStringLiteral("<h2>Method</h2><p>Authorised testing with Flux Red. Commands and output were recorded in the local run log. Test only what is listed in scope.</p>");
    h += QStringLiteral("<h2>Findings</h2>");
    if (findings.isEmpty()) h += QStringLiteral("<p>No findings were added.</p>");
    for (const Finding &f : findings) {
        h += QStringLiteral("<h3>%1 - %2</h3><table><tr><th>Severity</th><td>%3</td></tr><tr><th>Target</th><td>%4</td></tr><tr><th>Recorded</th><td>%5</td></tr></table>")
                 .arg(htmlEsc(f.title), htmlEsc(f.severity), htmlEsc(f.severity), htmlEsc(f.target), htmlEsc(f.created));
        if (!f.notes.isEmpty()) h += QStringLiteral("<p><b>Notes and fix:</b> %1</p>").arg(htmlEsc(f.notes));
        if (!f.evidence.isEmpty()) h += QStringLiteral("<pre>%1</pre>").arg(htmlEsc(f.evidence));
    }
    if (!draft) {
        h += QStringLiteral("<h2>Recent runs</h2><table><tr><th>Tool</th><th>Command</th><th>Status</th><th>Started</th></tr>");
        const auto runs = m_store->recentRuns(25);
        for (const RunRecord &r : runs)
            h += QStringLiteral("<tr><td>%1</td><td>%2</td><td>%3 (%4)</td><td>%5</td></tr>")
                     .arg(htmlEsc(r.tool), htmlEsc(r.command), htmlEsc(r.status)).arg(r.exitCode).arg(htmlEsc(r.started));
        h += QStringLiteral("</table>");
        const QStringList evidence = m_store->evidenceList();
        if (!evidence.isEmpty()) {
            h += QStringLiteral("<h2>Evidence</h2>");
            for (const QString &e : evidence) h += QStringLiteral("<div class=\"box\">%1</div>").arg(htmlEsc(e));
        }
    }
    h += QStringLiteral("</body></html>");
    return h;
}

void RedWindow::previewReport()
{
    QDialog dlg(this);
    dlg.setWindowTitle(QStringLiteral("Report preview"));
    dlg.resize(860, 680);
    auto *lay = new QVBoxLayout(&dlg);
    auto *view = new QTextBrowser(&dlg);
    view->setHtml(reportHtml(false));
    lay->addWidget(view);
    auto *bb = new QDialogButtonBox(QDialogButtonBox::Close, &dlg);
    connect(bb, &QDialogButtonBox::rejected, &dlg, &QDialog::reject);
    lay->addWidget(bb);
    dlg.exec();
}

void RedWindow::exportReport()
{
    QString dir = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    if (dir.isEmpty() || !QDir(dir).exists()) dir = QDir::homePath();
    QString path = QFileDialog::getSaveFileName(this, QStringLiteral("Export report PDF"),
        QDir(dir).filePath(QStringLiteral("flux-red-report.pdf")), QStringLiteral("PDF files (*.pdf)"));
    if (path.isEmpty()) return;
    if (!path.endsWith(QStringLiteral(".pdf"), Qt::CaseInsensitive)) path += QStringLiteral(".pdf");
    QPdfWriter writer(path);
    writer.setPageSize(QPageSize(QPageSize::A4));
    writer.setResolution(120);
    writer.setTitle(QStringLiteral("Flux Red security report"));
    QTextDocument doc;
    doc.setHtml(reportHtml(false));
    doc.print(&writer);
    m_store->audit(QStringLiteral("matt"), QStringLiteral("report-export"), QFileInfo(path).fileName());
    refreshAudit();
    QMessageBox::information(this, QStringLiteral("Report saved"), QStringLiteral("Saved PDF:\n%1").arg(path));
}

void RedWindow::writeContext()
{
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (runtime.isEmpty()) return;
    const QString dir = QDir(runtime).filePath(QStringLiteral("flux/ai/context"));
    QDir().mkpath(dir);

    QJsonObject ctx;
    ctx.insert(QStringLiteral("app"), QStringLiteral("flux-red"));
    ctx.insert(QStringLiteral("pid"), QCoreApplication::applicationPid());
    ctx.insert(QStringLiteral("private"), false);
    const Tool *t = currentTool();
    ctx.insert(QStringLiteral("selected_tool"), t ? t->id : QString());
    ctx.insert(QStringLiteral("running"), m_running);
    ctx.insert(QStringLiteral("command"), m_running ? m_runner->displayCommand() : QString());
    ctx.insert(QStringLiteral("output_tail"), consoleText().right(32768));
    ctx.insert(QStringLiteral("fake_network"), m_fakeNetwork);
    ctx.insert(QStringLiteral("keylogger_on"), m_keylogger);
    QJsonArray findings;
    for (const Finding &f : m_store->findings().mid(0, 20)) {
        QJsonObject o;
        o.insert(QStringLiteral("title"), f.title);
        o.insert(QStringLiteral("severity"), f.severity);
        o.insert(QStringLiteral("target"), f.target);
        findings.append(o);
    }
    ctx.insert(QStringLiteral("findings"), findings);

    QFile out(QDir(dir).filePath(QString::number(QCoreApplication::applicationPid()) + QStringLiteral(".json")));
    if (out.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        out.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        out.write(QJsonDocument(ctx).toJson(QJsonDocument::Compact));
    }
}

} // namespace flux::red
