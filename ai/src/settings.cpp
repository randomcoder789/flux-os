#include "socketclient.h"
#include "flux_theme.h"
#include "toolspanel.h"

#include <QApplication>
#include <QCheckBox>
#include <QClipboard>
#include <QColorDialog>
#include <QComboBox>
#include <QDoubleSpinBox>
#include <QFileDialog>
#include <QFrame>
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
#include <QSlider>
#include <QSpinBox>
#include <QTabWidget>
#include <QTextBrowser>
#include <QVBoxLayout>
#include <QWidget>
#include <QCoreApplication>
#include <QList>
#include <QListWidgetItem>
#include <QPair>
#include <QStringList>
#include <QtGlobal>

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

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("Flux"));
    QCoreApplication::setApplicationName(QStringLiteral("flux-settings"));
    app.setDesktopFileName(QStringLiteral("flux-settings"));
    flux::theme::apply(app, QStringLiteral("settings"));

    QTabWidget tabs;
    tabs.setWindowTitle(QStringLiteral("Flux Settings"));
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
    QObject::connect(fwOn, &QPushButton::clicked, fwStatus, [fwStatus, refreshFw] {
        const CmdResult r = run(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-firewall"), QStringLiteral("on")}, QByteArray(), 30000);
        QMessageBox::information(nullptr, QStringLiteral("Firewall"), r.exitCode == 0 ? QStringLiteral("Firewall is on.") : (r.err.isEmpty() ? r.out : r.err));
        refreshFw();
    });
    QObject::connect(fwOff, &QPushButton::clicked, fwStatus, [fwStatus, refreshFw] {
        if (QMessageBox::question(nullptr, QStringLiteral("Firewall"), QStringLiteral("Turn the firewall off? Incoming connections will be allowed until you turn it back on.")) != QMessageBox::Yes) return;
        const CmdResult r = run(QStringLiteral("pkexec"), {QStringLiteral("/usr/local/bin/flux-firewall"), QStringLiteral("off")}, QByteArray(), 30000);
        QMessageBox::information(nullptr, QStringLiteral("Firewall"), r.exitCode == 0 ? QStringLiteral("Firewall is off.") : (r.err.isEmpty() ? r.out : r.err));
        refreshFw();
    });
    refreshFw();
    // ── Appearance ────────────────────────────────────────────────────────
    auto *appearance = new QWidget;
    auto *alayout = new QVBoxLayout(appearance);
    auto *appInfo = new QLabel(QStringLiteral("One theme for the whole of Flux. Save writes ~/.config/flux/theme.toml and repaints the shell, apps, niri and terminal without logout."));
    appInfo->setWordWrap(true);
    alayout->addWidget(appInfo);

    auto *formGrid = new QHBoxLayout;
    auto *leftForm = new QFormLayout;
    auto *rightForm = new QFormLayout;
    formGrid->addLayout(leftForm, 1);
    formGrid->addLayout(rightForm, 1);
    alayout->addLayout(formGrid);

    auto currentTheme = [](const QString &key) -> QString {
        // Read from theme.json first, then fall back to defaults.
        const flux::theme::Colors c = flux::theme::load();
        if (key == QLatin1String("mode")) return c.mode;
        if (key == QLatin1String("accent")) return c.accent;
        if (key == QLatin1String("accent2")) return c.accent2;
        if (key == QLatin1String("panel")) return c.background;
        if (key == QLatin1String("blur")) return QString::number(c.blur);
        if (key == QLatin1String("radius")) return QString::number(c.radius);
        if (key == QLatin1String("bar_height")) return QString::number(c.barHeight);
        if (key == QLatin1String("font_scale")) return QString::number(c.fontScale);
        if (key == QLatin1String("wallpaper")) {
            const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("get"), QStringLiteral("appearance.wallpaper")});
            return r.out;
        }
        return QString();
    };

    auto *modeBox = new QComboBox;
    modeBox->addItems({QStringLiteral("dark"), QStringLiteral("light"), QStringLiteral("system")});
    const QString modeNow = currentTheme(QStringLiteral("mode"));
    if (modeBox->findText(modeNow) >= 0) modeBox->setCurrentText(modeNow);
    leftForm->addRow(QStringLiteral("Colour mode"), modeBox);

    auto *accentBtn = new QPushButton(currentTheme(QStringLiteral("accent")));
    auto *accent2Btn = new QPushButton(currentTheme(QStringLiteral("accent2")));
    auto *panelBtn = new QPushButton(currentTheme(QStringLiteral("panel")));
    auto paintSwatch = [](QPushButton *b, const QString &hex) {
        b->setText(hex);
        b->setStyleSheet(QStringLiteral("background:%1; color:%2; font-family:'JetBrainsMono Nerd Font','DejaVu Sans';")
                             .arg(hex, QColor(hex).lightness() < 130 ? QStringLiteral("#ffffff") : QStringLiteral("#1b1520")));
    };
    paintSwatch(accentBtn, accentBtn->text());
    paintSwatch(accent2Btn, accent2Btn->text());
    paintSwatch(panelBtn, panelBtn->text());
    auto pickColor = [&](QPushButton *b) {
        const QColor c = QColorDialog::getColor(QColor(b->text()), nullptr, b->text());
        if (c.isValid()) { paintSwatch(b, c.name()); }
    };
    QObject::connect(accentBtn, &QPushButton::clicked, accentBtn, [&, accentBtn] { pickColor(accentBtn); });
    QObject::connect(accent2Btn, &QPushButton::clicked, accent2Btn, [&, accent2Btn] { pickColor(accent2Btn); });
    QObject::connect(panelBtn, &QPushButton::clicked, panelBtn, [&, panelBtn] { pickColor(panelBtn); });
    leftForm->addRow(QStringLiteral("Accent colour"), accentBtn);
    leftForm->addRow(QStringLiteral("Accent partner"), accent2Btn);
    leftForm->addRow(QStringLiteral("Panel colour"), panelBtn);

    auto *presetRow = new QHBoxLayout;
    const QList<QPair<QString, QString>> presets = {
        {QStringLiteral("Violet"), QStringLiteral("#8b7cf6")}, {QStringLiteral("Teal"), QStringLiteral("#2dd4bf")},
        {QStringLiteral("Amber"), QStringLiteral("#f5b971")}, {QStringLiteral("Rose"), QStringLiteral("#ff5d6c")},
        {QStringLiteral("Moss"), QStringLiteral("#6fd6a8")}};
    for (const auto &pr : presets) {
        auto *b = new QPushButton(pr.first);
        b->setProperty("accent", pr.second);
        QObject::connect(b, &QPushButton::clicked, accentBtn, [b, accentBtn, paintSwatch] { paintSwatch(accentBtn, b->property("accent").toString()); });
        presetRow->addWidget(b);
    }
    leftForm->addRow(QStringLiteral("Presets"), presetRow);

    auto *blurSlider = new QSlider(Qt::Horizontal);
    blurSlider->setRange(0, 100);
    blurSlider->setValue(currentTheme(QStringLiteral("blur")).toInt());
    leftForm->addRow(QStringLiteral("Blur strength (0 = off)"), blurSlider);

    auto *radiusSpin = new QSpinBox;
    radiusSpin->setRange(0, 40);
    radiusSpin->setValue(currentTheme(QStringLiteral("radius")).toInt());
    leftForm->addRow(QStringLiteral("Corner radius"), radiusSpin);

    auto *barSpin = new QSpinBox;
    barSpin->setRange(28, 80);
    barSpin->setValue(currentTheme(QStringLiteral("bar_height")).toInt());
    rightForm->addRow(QStringLiteral("Bar height"), barSpin);

    auto *fontSpin = new QDoubleSpinBox;
    fontSpin->setRange(0.8, 1.5);
    fontSpin->setSingleStep(0.05);
    fontSpin->setValue(currentTheme(QStringLiteral("font_scale")).toDouble());
    rightForm->addRow(QStringLiteral("Font scale"), fontSpin);

    auto *wallEdit = new QLineEdit(currentTheme(QStringLiteral("wallpaper")));
    auto *wallRow = new QHBoxLayout;
    auto *wallBrowse = new QPushButton(QStringLiteral("Browse"));
    auto *wallGradient = new QPushButton(QStringLiteral("Gradient from accent"));
    wallRow->addWidget(wallEdit, 1); wallRow->addWidget(wallBrowse); wallRow->addWidget(wallGradient);
    rightForm->addRow(QStringLiteral("Wallpaper"), wallRow);

    auto *animCheck = new QCheckBox(QStringLiteral("Animation on (off by default)"));
    auto *touchCheck = new QCheckBox(QStringLiteral("Touch mode (bigger buttons)"));
    auto *widgetCheck = new QCheckBox(QStringLiteral("Desktop widgets on"));
    animCheck->setChecked(flux::theme::load().animation);
    touchCheck->setChecked(flux::theme::load().touchMode);
    widgetCheck->setChecked(flux::theme::load().widgets);
    rightForm->addRow(QString(), animCheck);
    rightForm->addRow(QString(), touchCheck);
    rightForm->addRow(QString(), widgetCheck);

    // Bar layout editor: order and visibility of the five bar items.
    auto *barGroup = new QGroupBox(QStringLiteral("Bar layout - tick to show, order top to bottom"));
    auto *barLayout = new QHBoxLayout(barGroup);
    auto *barList = new QListWidget;
    barList->setMinimumHeight(160);
    const QStringList known = {QStringLiteral("ai"), QStringLiteral("security"), QStringLiteral("clock"), QStringLiteral("battery"), QStringLiteral("network"), QStringLiteral("ram")};
    const QStringList labels = {QStringLiteral("AI button"), QStringLiteral("Security dot"), QStringLiteral("Clock"), QStringLiteral("Battery"), QStringLiteral("Network"), QStringLiteral("RAM and zram pill")};
    QStringList order;
    const CmdResult barRes = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("get"), QStringLiteral("bar.items")});
    for (const QString &part : barRes.out.split(QLatin1Char(','), Qt::SkipEmptyParts)) order << part.trimmed();
    QListWidgetItem *firstItem = nullptr;
    for (const QString &k : order) {
        const int idx = known.indexOf(k);
        if (idx < 0) continue;
        auto *it = new QListWidgetItem(labels.at(idx));
        it->setData(Qt::UserRole, k);
        it->setFlags(it->flags() | Qt::ItemIsUserCheckable);
        it->setCheckState(Qt::Checked);
        barList->addItem(it);
        if (!firstItem) firstItem = it;
    }
    for (int i = 0; i < known.size(); ++i) {
        bool present = false;
        for (int r = 0; r < barList->count(); ++r) if (barList->item(r)->data(Qt::UserRole).toString() == known.at(i)) present = true;
        if (present) continue;
        auto *it = new QListWidgetItem(labels.at(i));
        it->setData(Qt::UserRole, known.at(i));
        it->setFlags(it->flags() | Qt::ItemIsUserCheckable);
        it->setCheckState(i == 0 || i == 2 ? Qt::Checked : Qt::Unchecked);
        barList->addItem(it);
    }
    auto *barBtns = new QVBoxLayout;
    auto *barUp = new QPushButton(QStringLiteral("Up"));
    auto *barDown = new QPushButton(QStringLiteral("Down"));
    barBtns->addWidget(barUp); barBtns->addWidget(barDown); barBtns->addStretch(1);
    barLayout->addWidget(barList, 1); barLayout->addLayout(barBtns);
    auto moveItem = [barList](int delta) {
        const int row = barList->currentRow();
        const int target = row + delta;
        if (row < 0 || target < 0 || target >= barList->count()) return;
        QListWidgetItem *it = barList->takeItem(row);
        barList->insertItem(target, it);
        barList->setCurrentRow(target);
    };
    QObject::connect(barUp, &QPushButton::clicked, barList, [moveItem] { moveItem(-1); });
    QObject::connect(barDown, &QPushButton::clicked, barList, [moveItem] { moveItem(1); });

    auto *bottomRow = new QHBoxLayout;
    auto *preview = new QFrame;
    preview->setMinimumSize(300, 150);
    auto *statusLabel = new QLabel;
    statusLabel->setWordWrap(true);
    auto *saveBtn = new QPushButton(QStringLiteral("Save and apply"));
    auto *resetBtn = new QPushButton(QStringLiteral("Reset to Flux defaults"));
    auto *modeRow = new QHBoxLayout;
    for (const QString &m : {QStringLiteral("study"), QStringLiteral("build"), QStringLiteral("red"), QStringLiteral("focus")}) {
        auto *mb = new QPushButton(m.left(1).toUpper() + m.mid(1));
        QObject::connect(mb, &QPushButton::clicked, statusLabel, [m, statusLabel, wallEdit, accentBtn, accent2Btn, paintSwatch] {
            const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-mode"), {m});
            statusLabel->setText(r.exitCode == 0 ? QStringLiteral("Mode set: %1").arg(m) : (r.err.isEmpty() ? r.out : r.err));
            const CmdResult a = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("get"), QStringLiteral("accent")});
            const CmdResult a2 = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("get"), QStringLiteral("accent2")});
            const CmdResult w = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("get"), QStringLiteral("wallpaper")});
            if (!a.out.isEmpty()) paintSwatch(accentBtn, a.out);
            if (!a2.out.isEmpty()) paintSwatch(accent2Btn, a2.out);
            if (!w.out.isEmpty()) wallEdit->setText(w.out);
        });
        modeRow->addWidget(mb);
    }

    auto updatePreview = [preview, accentBtn, accent2Btn, panelBtn, radiusSpin, fontSpin, touchCheck] {
        const QString acc = accentBtn->text();
        const QString acc2 = accent2Btn->text();
        const QString pan = panelBtn->text();
        const QString fg = QColor(pan).lightness() < 130 ? QStringLiteral("#f0e9dd") : QStringLiteral("#2a231c");
        const int rad = radiusSpin->value();
        const int btnH = touchCheck->isChecked() ? 46 : 34;
        preview->setStyleSheet(QStringLiteral(
            "QFrame { background:%1; border:1px solid %2; border-radius:%3px; }"
            "QLabel { color:%4; background:transparent; border:none; font-family:'JetBrainsMono Nerd Font','DejaVu Sans'; }")
            .arg(pan, acc, QString::number(rad), fg));
        if (preview->layout()) delete preview->layout();
        auto *pl = new QVBoxLayout(preview);
        auto *top = new QHBoxLayout;
        auto *title = new QLabel(QStringLiteral("Flux / %1").arg(accentBtn->text()));
        auto *clock = new QLabel(QStringLiteral("21:07"));
        top->addWidget(title); top->addStretch(1); top->addWidget(clock);
        auto *mid = new QLabel(QStringLiteral("Preview: accent, panel, radius %1, font %2, buttons %3 px").arg(rad).arg(fontSpin->value(), 0, 'f', 2).arg(btnH));
        mid->setWordWrap(true);
        auto *bar = new QFrame;
        bar->setFixedHeight(6);
        bar->setStyleSheet(QStringLiteral("background:%1; border:none; border-radius:3px;").arg(acc2));
        auto *btn = new QPushButton(QStringLiteral("Accent button"));
        btn->setFixedHeight(btnH);
        btn->setStyleSheet(QStringLiteral("QPushButton { background:%1; color:%2; border:none; border-radius:%3px; font-family:'JetBrainsMono Nerd Font','DejaVu Sans'; font-size:%4px; padding:6px 12px; }")
                               .arg(acc, QColor(acc).lightness() < 140 ? QStringLiteral("#ffffff") : QStringLiteral("#17131f"), QString::number(qMax(0, rad - 4)), QString::number(qRound(13 * fontSpin->value()))));
        pl->addLayout(top); pl->addWidget(bar); pl->addWidget(mid); pl->addWidget(btn);
    };
    updatePreview();

    QObject::connect(modeBox, QOverload<int>::of(&QComboBox::currentIndexChanged), preview, [updatePreview] { updatePreview(); });
    QObject::connect(accentBtn, &QPushButton::clicked, preview, [updatePreview] { updatePreview(); });
    QObject::connect(accent2Btn, &QPushButton::clicked, preview, [updatePreview] { updatePreview(); });
    QObject::connect(panelBtn, &QPushButton::clicked, preview, [updatePreview] { updatePreview(); });
    QObject::connect(radiusSpin, QOverload<int>::of(&QSpinBox::valueChanged), preview, [updatePreview] { updatePreview(); });
    QObject::connect(fontSpin, QOverload<double>::of(&QDoubleSpinBox::valueChanged), preview, [updatePreview] { updatePreview(); });
    QObject::connect(touchCheck, &QCheckBox::toggled, preview, [updatePreview] { updatePreview(); });
    QObject::connect(wallBrowse, &QPushButton::clicked, statusLabel, [wallEdit, statusLabel] {
        const QString f = QFileDialog::getOpenFileName(nullptr, QStringLiteral("Choose wallpaper"), QString(), QStringLiteral("Images (*.png *.jpg *.jpeg *.webp)"));
        if (!f.isEmpty()) wallEdit->setText(f);
    });
    QObject::connect(wallGradient, &QPushButton::clicked, statusLabel, [accentBtn, accent2Btn, wallEdit, statusLabel] {
        // Save the accent first so the gradient uses the current choice.
        run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("set"), QStringLiteral("accent"), accentBtn->text()});
        run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("set"), QStringLiteral("accent2"), accent2Btn->text()});
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-wallpaper"), {QStringLiteral("set")}, QByteArray(), 30000);
        if (r.exitCode == 0 && !r.out.isEmpty()) wallEdit->setText(r.out.trimmed().section(QLatin1Char('\n'), -1));
        statusLabel->setText(QStringLiteral("Gradient wallpaper made from the accent colours."));
    });
    QObject::connect(resetBtn, &QPushButton::clicked, statusLabel, [statusLabel] {
        if (QMessageBox::question(nullptr, QStringLiteral("Appearance"), QStringLiteral("Reset all Flux colours and layout to defaults?")) != QMessageBox::Yes) return;
        const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("reset")});
        statusLabel->setText(r.exitCode == 0 ? QStringLiteral("Theme reset. Reopen Settings to see the new controls.") : (r.err.isEmpty() ? r.out : r.err));
    });
    QObject::connect(saveBtn, &QPushButton::clicked, statusLabel, [=] {
        QStringList argsList;
        auto setKey = [&](const QString &k, const QString &v) {
            const CmdResult r = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("set"), k, v});
            if (r.exitCode != 0) statusLabel->setText(r.err.isEmpty() ? r.out : r.err);
        };
        setKey(QStringLiteral("mode"), modeBox->currentText());
        setKey(QStringLiteral("accent"), accentBtn->text());
        setKey(QStringLiteral("accent2"), accent2Btn->text());
        setKey(QStringLiteral("panel"), panelBtn->text());
        setKey(QStringLiteral("blur"), QString::number(blurSlider->value()));
        setKey(QStringLiteral("radius"), QString::number(radiusSpin->value()));
        setKey(QStringLiteral("bar_height"), QString::number(barSpin->value()));
        setKey(QStringLiteral("font_scale"), QString::number(fontSpin->value(), 'f', 2));
        setKey(QStringLiteral("wallpaper"), wallEdit->text().trimmed());
        setKey(QStringLiteral("animation"), animCheck->isChecked() ? QStringLiteral("true") : QStringLiteral("false"));
        setKey(QStringLiteral("touch_mode"), touchCheck->isChecked() ? QStringLiteral("true") : QStringLiteral("false"));
        setKey(QStringLiteral("widgets"), widgetCheck->isChecked() ? QStringLiteral("true") : QStringLiteral("false"));
        QStringList shown;
        for (int r = 0; r < barList->count(); ++r) {
            QListWidgetItem *it = barList->item(r);
            if (it->checkState() == Qt::Checked) shown << it->data(Qt::UserRole).toString();
        }
        if (shown.isEmpty()) shown << QStringLiteral("clock");
        const CmdResult barSave = run(QStringLiteral("/usr/local/bin/flux-theme"), {QStringLiteral("set"), QStringLiteral("bar.items"), shown.join(QLatin1Char(','))});
        if (barSave.exitCode != 0) statusLabel->setText(barSave.err.isEmpty() ? barSave.out : barSave.err);
        else statusLabel->setText(QStringLiteral("Saved. All Flux apps repaint now."));
        updatePreview();
    });

    bottomRow->addWidget(preview, 1);
    auto *sideCol = new QVBoxLayout;
    sideCol->addLayout(modeRow);
    sideCol->addWidget(saveBtn);
    sideCol->addWidget(resetBtn);
    sideCol->addWidget(statusLabel, 1);
    bottomRow->addLayout(sideCol);

    alayout->addWidget(barGroup);
    alayout->addLayout(bottomRow);
    alayout->addStretch(1);
    tabs.addTab(appearance, QStringLiteral("Appearance"));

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
    QObject::connect(updInstall, &QPushButton::clicked, updStatus, [updStatus, refreshUpd] {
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
    QObject::connect(aiOn, &QPushButton::clicked, aiStatus, [aiStatus, refreshAi] {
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

    // ── Flux AI tools ────────────────────────────────────────────────────
    auto *aiTools = new QWidget;
    auto *aitl = new QVBoxLayout(aiTools);
    QVector<flux::tools::Entry> aiEntries = {
        {QStringLiteral("1. Chat with attachments"), {QStringLiteral("chat")}, QStringLiteral("Extra: \"question\" --file doc.txt --image pic.png --folder dir")},
        {QStringLiteral("2. Screen-aware help"), {QStringLiteral("screen")}, QStringLiteral("Optional question, e.g. \"how do I fix this?\"")},
        {QStringLiteral("3. Voice in and out"), {QStringLiteral("voice"), QStringLiteral("in")}, QStringLiteral("in = speech to text, out = speak text")},
        {QStringLiteral("4. Web answers with sources"), {QStringLiteral("web")}, QStringLiteral("Extra: your question")},
        {QStringLiteral("5. Deep research mode"), {QStringLiteral("web"), QStringLiteral("--mode"), QStringLiteral("research")}, QStringLiteral("Extra: topic --pages 5 --out report.md")},
        {QStringLiteral("6. Offline mode"), {QStringLiteral("offline")}, QStringLiteral("on | off | status (local model only)")},
        {QStringLiteral("7. Model picker (cost and speed)"), {QStringLiteral("models")}, QStringLiteral("Shows local, OpenRouter and Freebuff status")},
        {QStringLiteral("8. Command builder"), {QStringLiteral("command")}, QStringLiteral("Extra: what you want to do (add --yes to run)")},
        {QStringLiteral("9. Extra virtual mouse and keyboard"), {QStringLiteral("control")}, QStringLiteral("status | on --confirm | off | panic")},
        {QStringLiteral("10. Record and repeat"), {QStringLiteral("record"), QStringLiteral("list")}, QStringLiteral("start --name task | step \"run: cmd\" | stop | replay --name task")},
        {QStringLiteral("11. Scheduled jobs in plain words"), {QStringLiteral("schedule"), QStringLiteral("list")}, QStringLiteral("Extra: add \"every Friday at 6 tidy Downloads\" | run | remove --id 1")},
        {QStringLiteral("12. App actions"), {QStringLiteral("action")}, QStringLiteral("Extra: \"change the theme to ocean-deep\" | \"start focus mode\" | \"start a screenshot\"")},
        {QStringLiteral("13. Image generator"), {QStringLiteral("image")}, QStringLiteral("Extra: prompt --style cozy --size 1024x1024 --out pic.png")},
        {QStringLiteral("14. Document creation"), {QStringLiteral("doc")}, QStringLiteral("Extra: \"make a 2-page study guide on X\" --out guide.md")},
        {QStringLiteral("15. Slides and spreadsheet builder"), {QStringLiteral("table")}, QStringLiteral("Extra: prompt --kind slides|sheet --out file")},
        {QStringLiteral("16. Code helper"), {QStringLiteral("code"), QStringLiteral("explain")}, QStringLiteral("explain|write|fix|test --file main.cpp --text \"...\"")},
        {QStringLiteral("17. Terminal assistant"), {QStringLiteral("terminal")}, QStringLiteral("Extra: --file error.log or --text \"error message\"")},
        {QStringLiteral("18. Tutor mode"), {QStringLiteral("tutor")}, QStringLiteral("Extra: question (add --full-answer for the full answer)")},
        {QStringLiteral("19. Quiz maker"), {QStringLiteral("chat")}, QStringLiteral("Extra: \"make a quiz from\" --file notes.txt --folder scans/")},
        {QStringLiteral("20. Flashcards with spaced review"), {QStringLiteral("cards"), QStringLiteral("review")}, QStringLiteral("add \"Q|A\" | review | grade --id N --correct | sync --dest cards.json")},
        {QStringLiteral("21. Meeting and class notes"), {QStringLiteral("meeting")}, QStringLiteral("Extra: --file notes.txt or audio file")},
        {QStringLiteral("22. Translation side by side"), {QStringLiteral("translate"), QStringLiteral("French")}, QStringLiteral("Extra: --file doc.txt --side-by-side")},
        {QStringLiteral("23. Preference memory"), {QStringLiteral("memory"), QStringLiteral("list")}, QStringLiteral("add \"I like short answers\" | delete --id 1 | clear")},
        {QStringLiteral("27. Undo history for AI actions"), {QStringLiteral("undo-history"), QStringLiteral("list")}, QStringLiteral("list | undo | clear")},
        {QStringLiteral("28. Flux AI wheel extras"), {QStringLiteral("wheel"), QStringLiteral("list")}, QStringLiteral("Shows recent chats and the mic button in the wheel")},
    };
    auto *aiToolsPanel = new flux::tools::Panel(QStringLiteral("/usr/local/bin/flux-ai-tools"), aiEntries, aiTools);
    aitl->addWidget(aiToolsPanel, 1);
    tabs.addTab(aiTools, QStringLiteral("AI tools"));

    const QString wanted = app.arguments().size() > 1 ? app.arguments().at(1).toLower() : QString();
    if (!wanted.isEmpty()) {
        for (int i = 0; i < tabs.count(); ++i) {
            if (tabs.tabText(i).toLower() == wanted) { tabs.setCurrentIndex(i); break; }
        }
    }
    tabs.show();
    return app.exec();
}
