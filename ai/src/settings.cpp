#include "socketclient.h"

#include <QApplication>
#include <QClipboard>
#include <QComboBox>
#include <QFormLayout>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QTabWidget>
#include <QTextBrowser>
#include <QVBoxLayout>
#include <QWidget>

using namespace flux::ai;

struct CmdResult {
    int exitCode = -1;
    QString out;
    QString err;
};

static CmdResult run(const QString &program, const QStringList &args, const QByteArray &stdinData = QByteArray(), int timeout = 20000)
{
    QProcess p;
    p.start(program, args);
    if (!stdinData.isEmpty()) p.write(stdinData);
    p.closeWriteChannel();
    CmdResult r;
    if (!p.waitForFinished(timeout)) { p.kill(); r.err = QStringLiteral("timed out"); r.exitCode = -1; return r; }
    r.exitCode = p.exitStatus() == QProcess::NormalExit ? p.exitCode() : -1;
    r.out = QString::fromUtf8(p.readAllStandardOutput()).trimmed();
    r.err = QString::fromUtf8(p.readAllStandardError()).trimmed();
    return r;
}

static QString settingsStyle()
{
    return QStringLiteral(
        "QMainWindow, QWidget { background:#0f1419; color:#d8e0e6; }"
        "QTabWidget::pane { border:1px solid #26323c; } QTabBar::tab { background:#171f26; color:#b9c6d0; padding:10px 14px; } QTabBar::tab:selected { background:#27404a; color:#fff; }"
        "QLineEdit, QPlainTextEdit, QTextBrowser, QListWidget { background:#141b22; color:#e7edf3; border:1px solid #2a3742; border-radius:6px; padding:7px; font-size:14px; }"
        "QPushButton { background:#1d2a33; color:#e6edf3; border:1px solid #33434f; border-radius:8px; padding:10px 14px; min-height:40px; font-size:14px; }"
        "QPushButton:hover { background:#263844; } QLabel { color:#b8c4ce; }");
}

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-settings"));
    app.setDesktopFileName(QStringLiteral("flux-settings"));
    app.setStyleSheet(settingsStyle());

    QTabWidget tabs;
    tabs.setWindowTitle(QStringLiteral("Flux Settings - Security"));
    tabs.resize(900, 660);

    // ── Firewall ──────────────────────────────────────────────────────────
    auto *fw = new QWidget;
    auto *fwl = new QVBoxLayout(fw);
    auto *fwInfo = new QLabel(QStringLiteral("nftables is on by default: incoming connections are denied, outgoing are allowed.\nSSH is not installed. No service should listen on a public port."));
    fwInfo->setWordWrap(true);
    auto *fwStatus = new QLabel;
    fwStatus->setWordWrap(true);
    auto *fwRow = new QHBoxLayout;
    auto *fwRefresh = new QPushButton(QStringLiteral("Refresh"));
    auto *fwOn = new QPushButton(QStringLiteral("Turn firewall on"));
    auto *fwOff = new QPushButton(QStringLiteral("Turn firewall off"));
    fwRow->addWidget(fwRefresh); fwRow->addWidget(fwOn); fwRow->addWidget(fwOff); fwRow->addStretch(1);
    fwl->addWidget(fwInfo); fwl->addWidget(fwStatus); fwl->addLayout(fwRow); fwl->addStretch(1);
    auto refreshFw = [fwStatus] {
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-firewall"), {QStringLiteral("status")});
        fwStatus->setText(r.out.isEmpty() ? (r.err.isEmpty() ? QStringLiteral("Status unknown") : r.err) : r.out);
    };
    QObject::connect(fwRefresh, &QPushButton::clicked, fwStatus, refreshFw);
    QObject::connect(fwOn, &QPushButton::clicked, fwStatus, [fwStatus] {
        const CmdResult r = run(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-firewall"), QStringLiteral("on")}, QByteArray(), 30000);
        QMessageBox::information(nullptr, QStringLiteral("Firewall"), r.exitCode == 0 ? QStringLiteral("Firewall is on.") : (r.err.isEmpty() ? r.out : r.err));
        refreshFw();
    });
    QObject::connect(fwOff, &QPushButton::clicked, fwStatus, [fwStatus] {
        if (QMessageBox::question(nullptr, QStringLiteral("Firewall"), QStringLiteral("Turn the firewall off? Incoming connections will be allowed until you turn it back on.")) != QMessageBox::Yes) return;
        const CmdResult r = run(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-firewall"), QStringLiteral("off")}, QByteArray(), 30000);
        QMessageBox::information(nullptr, QStringLiteral("Firewall"), r.exitCode == 0 ? QStringLiteral("Firewall is off.") : (r.err.isEmpty() ? r.out : r.err));
        refreshFw();
    });
    refreshFw();
    tabs.addTab(fw, QStringLiteral("Firewall"));

    // ── Connections ───────────────────────────────────────────────────────
    auto *conn = new QWidget;
    auto *cl = new QVBoxLayout(conn);
    auto *connInfo = new QLabel(QStringLiteral("Open network connections and the program that owns each one (from ss)."));
    auto *connView = new QPlainTextEdit;
    connView->setReadOnly(true);
    connView->setLineWrapMode(QPlainTextEdit::NoWrap);
    auto *connRefresh = new QPushButton(QStringLiteral("Refresh connections"));
    auto refreshConn = [connView] {
        CmdResult r = run(QStringLiteral("ss"), {QStringLiteral("-tunap")}, QByteArray(), 10000);
        if (r.exitCode != 0 || r.out.isEmpty()) {
            CmdResult r2 = run(QStringLiteral("pkexec"), {QStringLiteral("ss"), QStringLiteral("-tunap")}, QByteArray(), 30000);
            if (r2.exitCode == 0) r = r2;
        }
        connView->setPlainText(r.exitCode == 0 ? r.out : (r.err.isEmpty() ? r.out : r.err));
    };
    QObject::connect(connRefresh, &QPushButton::clicked, connView, refreshConn);
    cl->addWidget(connInfo); cl->addWidget(connRefresh); cl->addWidget(connView, 1);
    refreshConn();
    tabs.addTab(conn, QStringLiteral("Connections"));

    // ── Vault ─────────────────────────────────────────────────────────────
    auto *vault = new QWidget;
    auto *vl = new QVBoxLayout(vault);
    auto *vaultInfo = new QLabel(QStringLiteral("Small password vault. Secrets are stored in the system keyring (gnome-keyring), not in a Flux file.\nThe keyring locks with your session and needs your login password to unlock after login."));
    vaultInfo->setWordWrap(true);
    auto *vForm = new QHBoxLayout;
    auto *vAccount = new QLineEdit; vAccount->setPlaceholderText(QStringLiteral("Account name, for example school email"));
    auto *vSecret = new QLineEdit; vSecret->setPlaceholderText(QStringLiteral("Password")); vSecret->setEchoMode(QLineEdit::Password);
    auto *vAdd = new QPushButton(QStringLiteral("Save"));
    vForm->addWidget(vAccount, 1); vForm->addWidget(vSecret, 1); vForm->addWidget(vAdd);
    auto *vList = new QListWidget;
    auto *vRow = new QHBoxLayout;
    auto *vCopy = new QPushButton(QStringLiteral("Copy selected password"));
    auto *vDelete = new QPushButton(QStringLiteral("Delete selected"));
    vRow->addWidget(vCopy); vRow->addWidget(vDelete); vRow->addStretch(1);
    vl->addWidget(vaultInfo); vl->addLayout(vForm); vl->addWidget(vList, 1); vl->addLayout(vRow);
    auto refreshVault = [vList] {
        vList->clear();
        const CmdResult r = run(QStringLiteral("secret-tool"), {QStringLiteral("search"), QStringLiteral("--all"), QStringLiteral("service"), QStringLiteral("flux-vault")}, QByteArray(), 10000);
        QStringList seen;
        for (const QString &line : r.out.split(QLatin1Char('\n'))) {
            const QString t = line.trimmed();
            if (t.startsWith(QStringLiteral("attribute.account = "))) {
                const QString name = t.section(QStringLiteral(" = "), 1).trimmed();
                if (!name.isEmpty() && !seen.contains(name)) { seen << name; vList->addItem(name); }
            }
        }
        if (vList->count() == 0) vList->addItem(QStringLiteral("(vault is empty or keyring is locked)"));
    };
    QObject::connect(vAdd, &QPushButton::clicked, vList, [=] {
        const QString account = vAccount->text().trimmed();
        const QString secret = vSecret->text();
        if (account.isEmpty() || secret.isEmpty()) { QMessageBox::warning(nullptr, QStringLiteral("Vault"), QStringLiteral("Enter an account name and a password.")); return; }
        const CmdResult r = run(QStringLiteral("secret-tool"), {QStringLiteral("store"), QStringLiteral("--label=Flux Vault"), QStringLiteral("service"), QStringLiteral("flux-vault"), QStringLiteral("account"), account}, secret.toUtf8() + "\n", 15000);
        if (r.exitCode != 0) QMessageBox::warning(nullptr, QStringLiteral("Vault"), r.err.isEmpty() ? QStringLiteral("Could not save. Is the keyring unlocked?") : r.err);
        vSecret->clear();
        refreshVault();
    });
    QObject::connect(vCopy, &QPushButton::clicked, vList, [=] {
        const QListWidgetItem *it = vList->currentItem();
        if (!it) return;
        const CmdResult r = run(QStringLiteral("secret-tool"), {QStringLiteral("lookup"), QStringLiteral("service"), QStringLiteral("flux-vault"), QStringLiteral("account"), it->text()}, QByteArray(), 10000);
        if (r.exitCode == 0 && !r.out.isEmpty()) {
            QApplication::clipboard()->setText(r.out);
            QMessageBox::information(nullptr, QStringLiteral("Vault"), QStringLiteral("Password copied. Clear the clipboard when you finish."));
        } else QMessageBox::warning(nullptr, QStringLiteral("Vault"), QStringLiteral("Could not read it. The keyring may be locked."));
    });
    QObject::connect(vDelete, &QPushButton::clicked, vList, [=] {
        const QListWidgetItem *it = vList->currentItem();
        if (!it) return;
        if (QMessageBox::question(nullptr, QStringLiteral("Vault"), QStringLiteral("Delete the password for '%1'?").arg(it->text())) != QMessageBox::Yes) return;
        run(QStringLiteral("secret-tool"), {QStringLiteral("clear"), QStringLiteral("service"), QStringLiteral("flux-vault"), QStringLiteral("account"), it->text()});
        refreshVault();
    });
    refreshVault();
    tabs.addTab(vault, QStringLiteral("Vault"));

    // ── Updates ───────────────────────────────────────────────────────────
    auto *upd = new QWidget;
    auto *ul = new QVBoxLayout(upd);
    auto *updInfo = new QLabel(QStringLiteral("Security updates are checked once a day. Flux takes a rollback snapshot before it updates.\nOnly signed packages are accepted."));
    updInfo->setWordWrap(true);
    auto *updStatus = new QLabel;
    updStatus->setWordWrap(true);
    auto *updRow = new QHBoxLayout;
    auto *updCheck = new QPushButton(QStringLiteral("Check now"));
    auto *updInstall = new QPushButton(QStringLiteral("Install updates now"));
    updRow->addWidget(updCheck); updRow->addWidget(updInstall); updRow->addStretch(1);
    ul->addWidget(updInfo); ul->addWidget(updStatus); ul->addLayout(updRow); ul->addStretch(1);
    auto refreshUpd = [updStatus] {
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux"), {QStringLiteral("updates"), QStringLiteral("status")});
        updStatus->setText(r.out.isEmpty() ? r.err : r.out);
    };
    QObject::connect(updCheck, &QPushButton::clicked, updStatus, [updStatus, refreshUpd] {
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-update-check"), {}, QByteArray(), 120000);
        updStatus->setText(r.out.isEmpty() ? (r.err.isEmpty() ? QStringLiteral("Check finished.") : r.err) : r.out);
        refreshUpd();
    });
    QObject::connect(updInstall, &QPushButton::clicked, updStatus, [updStatus] {
        if (QMessageBox::question(nullptr, QStringLiteral("Updates"), QStringLiteral("Take a rollback snapshot and install all signed updates now?")) != QMessageBox::Yes) return;
        const CmdResult r = run(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux"), QStringLiteral("update")}, QByteArray(), 900000);
        QMessageBox::information(nullptr, QStringLiteral("Updates"), r.exitCode == 0 ? QStringLiteral("Updates finished. Reboot if the kernel or libraries changed.") : (r.err.isEmpty() ? r.out : r.err));
        refreshUpd();
    });
    refreshUpd();
    tabs.addTab(upd, QStringLiteral("Updates"));

    // ── Security audit ────────────────────────────────────────────────────
    auto *audit = new QWidget;
    auto *al = new QVBoxLayout(audit);
    auto *auditView = new QTextBrowser;
    auto *auditRun = new QPushButton(QStringLiteral("Run quick security audit"));
    auto runAudit = [auditView] {
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux"), {QStringLiteral("security")}, QByteArray(), 30000);
        auditView->setPlainText(r.out.isEmpty() ? r.err : r.out);
    };
    QObject::connect(auditRun, &QPushButton::clicked, auditView, runAudit);
    al->addWidget(auditRun); al->addWidget(auditView, 1);
    runAudit();
    tabs.addTab(audit, QStringLiteral("Audit"));

    // ── AI ────────────────────────────────────────────────────────────────
    auto *ai = new QWidget;
    auto *ail = new QVBoxLayout(ai);
    auto *aiInfo = new QLabel(QStringLiteral("Flux AI helper starts only when used and exits after 5 minutes idle.\nAI control is off until you turn it on. It stays supervised; use SUPER+SHIFT+X to stop it at once."));
    aiInfo->setWordWrap(true);
    auto *aiStatus = new QLabel;
    aiStatus->setWordWrap(true);
    auto *aiRow = new QHBoxLayout;
    auto *aiRefresh = new QPushButton(QStringLiteral("Refresh status"));
    auto *aiPanel = new QPushButton(QStringLiteral("Open AI panel"));
    auto *aiOn = new QPushButton(QStringLiteral("Turn AI control ON"));
    auto *aiOff = new QPushButton(QStringLiteral("Turn AI control off"));
    aiRow->addWidget(aiRefresh); aiRow->addWidget(aiPanel); aiRow->addWidget(aiOn); aiRow->addWidget(aiOff); aiRow->addStretch(1);
    ail->addWidget(aiInfo); ail->addWidget(aiStatus); ail->addLayout(aiRow); ail->addStretch(1);
    auto refreshAi = [aiStatus] {
        QStringList s;
        const CmdResult r1 = run(QStringLiteral("/usr/local/bin/flux"), {QStringLiteral("ai"), QStringLiteral("status")});
        s << r1.out;
        const CmdResult r2 = run(QStringLiteral("flux-ai-control"), {QStringLiteral("status")});
        s << r2.out;
        s.removeAll(QString());
        aiStatus->setText(s.join(QLatin1Char('\n')));
    };
    QObject::connect(aiRefresh, &QPushButton::clicked, aiStatus, refreshAi);
    QObject::connect(aiPanel, &QPushButton::clicked, aiStatus, [] {
        QProcess::startDetached(QStringLiteral("quickshell"), {QStringLiteral("-c"), QStringLiteral("/usr/share/rime-shell"), QStringLiteral("ipc"), QStringLiteral("call"), QStringLiteral("ai-panel"), QStringLiteral("toggle")});
    });
    QObject::connect(aiOn, &QPushButton::clicked, aiStatus, [aiStatus] {
        bool ok = false;
        const QString answer = QInputDialog::getText(nullptr, QStringLiteral("Turn on AI control"),
            QStringLiteral("AI control can move the mouse and type on this computer.\nA red badge shows while it is on. SUPER+SHIFT+X stops it at once.\nPasswords and payments still need your approval.\n\nType ENABLE to turn it on:"),
            QLineEdit::Normal, QString(), &ok);
        if (!ok || answer.trimmed() != QStringLiteral("ENABLE")) return;
        const CmdResult r = run(QStringLiteral("flux-ai-control"), {QStringLiteral("on"), QStringLiteral("--confirm"), QStringLiteral("ENABLE")}, QByteArray(), 15000);
        QMessageBox::information(nullptr, QStringLiteral("AI control"), r.exitCode == 0 ? r.out : (r.err.isEmpty() ? r.out : r.err));
        refreshAi();
    });
    QObject::connect(aiOff, &QPushButton::clicked, aiStatus, [aiStatus, refreshAi] {
        run(QStringLiteral("flux-ai-control"), {QStringLiteral("off")});
        refreshAi();
    });
    refreshAi();
    tabs.addTab(ai, QStringLiteral("AI"));

    tabs.show();
    return app.exec();
}
