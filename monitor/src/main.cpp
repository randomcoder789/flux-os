// Flux Monitor - task manager for Flux OS.
// Live RAM/zram/CPU/temperature header with a safe Trim RAM button, a process
// table grouped by app with custom actions (freeze, unfreeze, lower or raise
// priority, restart, end, protect, pin), a per-app volume slider, and the
// Flux Optimise auto-trim switch with its last runs.
//
// Light on RAM: one table, one 2 s timer while the window is open, direct
// /proc reads (no ps, no helper daemon). Theme follows theme.json live and
// honours the per-app theme setting for "monitor".
#include "flux_theme.h"

#include <QAbstractItemView>
#include <QAction>
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGroupBox>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QProcess>
#include <QProgressBar>
#include <QPushButton>
#include <QSet>
#include <QSlider>
#include <QDateTime>
#include <QList>
#include <QMap>
#include <QMenu>
#include <QPair>
#include <QPoint>
#include <QSignalBlocker>
#include <QStatusBar>
#include <QStringList>
#include <QTableWidget>
#include <QTextStream>
#include <QTimer>
#include <QVBoxLayout>
#include <QWidget>

#include <algorithm>
#include <unistd.h>

namespace {

QString readFile(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return QString();
    return QString::fromUtf8(f.readAll());
}

QString configDir()
{
    QString base = qEnvironmentVariable("XDG_CONFIG_HOME");
    if (base.isEmpty()) base = QDir::homePath() + QStringLiteral("/.config");
    return base + QStringLiteral("/flux");
}

QString stateDir()
{
    QString base = qEnvironmentVariable("XDG_STATE_HOME");
    if (base.isEmpty()) base = QDir::homePath() + QStringLiteral("/.local/state");
    return base + QStringLiteral("/flux");
}

bool isCritical(const QString &name, int pid)
{
    static const QSet<QString> critical = {
        QStringLiteral("systemd"), QStringLiteral("init"), QStringLiteral("niri"),
        QStringLiteral("quickshell"), QStringLiteral("dbus-daemon"), QStringLiteral("dbus-broker"),
        QStringLiteral("systemd-journal"), QStringLiteral("systemd-logind"),
        QStringLiteral("systemd-udevd"), QStringLiteral("systemd-userwor"),
        QStringLiteral("systemd-timesyn"), QStringLiteral("systemd-resolve"),
        QStringLiteral("systemd-network"), QStringLiteral("greetd"), QStringLiteral("login"),
        QStringLiteral("earlyoom"), QStringLiteral("polkitd"), QStringLiteral("upowerd"),
        QStringLiteral("flux-optimise"),
    };
    return pid <= 1 || critical.contains(name);
}

struct Proc {
    int pid = 0;
    QString name;
    double rss = 0.0;
    double cpu = 0.0;
    QString state;
    QString user;
};

struct MonitorState {
    QStringList protectedApps;
    QStringList pinnedApps;
};

MonitorState loadState()
{
    MonitorState s;
    const QString path = configDir() + QStringLiteral("/monitor.json");
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return s;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (const QJsonValue &v : o.value(QStringLiteral("protected")).toArray())
        s.protectedApps << v.toString();
    for (const QJsonValue &v : o.value(QStringLiteral("pinned")).toArray())
        s.pinnedApps << v.toString();
    return s;
}

void saveState(const MonitorState &s)
{
    QDir().mkpath(configDir());
    QJsonObject o;
    o.insert(QStringLiteral("protected"), QJsonArray::fromStringList(s.protectedApps));
    o.insert(QStringLiteral("pinned"), QJsonArray::fromStringList(s.pinnedApps));
    QFile f(configDir() + QStringLiteral("/monitor.json"));
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(o).toJson(QJsonDocument::Indented));
}

QString runCapture(const QString &program, const QStringList &args, int timeoutMs = 4000)
{
    QProcess p;
    p.start(program, args);
    if (!p.waitForStarted(1500)) return QString();
    if (!p.waitForFinished(timeoutMs)) { p.kill(); return QString(); }
    return QString::fromUtf8(p.readAllStandardOutput()).trimmed();
}

class MonitorWindow : public QWidget
{
public:
    explicit MonitorWindow(QWidget *parent = nullptr) : QWidget(parent)
    {
        setWindowTitle(QStringLiteral("Flux Monitor"));
        resize(1040, 720);
        state = loadState();
        prevTimeMs = QDateTime::currentMSecsSinceEpoch();

        auto *outer = new QVBoxLayout(this);
        outer->setContentsMargins(16, 16, 16, 16);
        outer->setSpacing(10);

        // ── Header: memory, CPU, temperature, uptime, Trim RAM ────────────
        auto *head = new QGroupBox(QStringLiteral("Flux Monitor"));
        auto *hv = new QVBoxLayout(head);
        auto *topRow = new QHBoxLayout;
        auto *titles = new QVBoxLayout;
        ramLabel = new QLabel(QStringLiteral("Reading memory..."));
        ramLabel->setStyleSheet(QStringLiteral("font-size:15px; font-weight:600; color:palette(text);"));
        statsLabel = new QLabel(QStringLiteral("CPU --  Temp --  Uptime --"));
        titles->addWidget(ramLabel);
        titles->addWidget(statsLabel);
        topRow->addLayout(titles, 1);
        trimBtn = new QPushButton(QStringLiteral("Trim RAM"));
        trimBtn->setObjectName(QStringLiteral("trimButton"));
        trimBtn->setMinimumHeight(48);
        trimBtn->setToolTip(QStringLiteral("Safe trim: sync, drop clean page cache, compact memory, trim zram. Never kills apps."));
        topRow->addWidget(trimBtn);
        hv->addLayout(topRow);
        ramBar = new QProgressBar();
        ramBar->setRange(0, 100);
        ramBar->setTextVisible(false);
        ramBar->setFixedHeight(14);
        hv->addWidget(ramBar);
        trimResult = new QLabel(QStringLiteral("Trim result appears here."));
        trimResult->setWordWrap(true);
        hv->addWidget(trimResult);
        outer->addWidget(head);

        // ── Process list and actions ───────────────────────────────────────
        auto *procBox = new QGroupBox(QStringLiteral("Processes (sorted by RAM, grouped by app)"));
        auto *pv = new QVBoxLayout(procBox);
        auto *filterRow = new QHBoxLayout;
        auto *filterLabel = new QLabel(QStringLiteral("Search"));
        search = new QLineEdit();
        search->setPlaceholderText(QStringLiteral("Filter by app or PID"));
        search->setClearButtonEnabled(true);
        filterRow->addWidget(filterLabel);
        filterRow->addWidget(search, 1);
        summary = new QLabel();
        filterRow->addWidget(summary);
        pv->addLayout(filterRow);

        table = new QTableWidget(0, 6);
        table->setHorizontalHeaderLabels({QStringLiteral("App"), QStringLiteral("PID"), QStringLiteral("RAM (MiB)"),
                                          QStringLiteral("CPU %"), QStringLiteral("Status"), QStringLiteral("User")});
        table->verticalHeader()->setVisible(false);
        table->horizontalHeader()->setSectionResizeMode(0, QHeaderView::Stretch);
        for (int c = 1; c < 6; ++c)
            table->horizontalHeader()->setSectionResizeMode(c, QHeaderView::ResizeToContents);
        table->setSelectionBehavior(QAbstractItemView::SelectRows);
        table->setSelectionMode(QAbstractItemView::SingleSelection);
        table->setEditTriggers(QAbstractItemView::NoEditTriggers);
        table->setContextMenuPolicy(Qt::CustomContextMenu);
        table->setMinimumHeight(220);
        pv->addWidget(table, 1);

        auto *actRow = new QHBoxLayout;
        auto addAct = [&](const QString &text, const QString &tip, auto slot) {
            auto *b = new QPushButton(text);
            b->setToolTip(tip);
            connect(b, &QPushButton::clicked, this, slot);
            actRow->addWidget(b);
            return b;
        };
        addAct(QStringLiteral("Freeze"), QStringLiteral("Pause the app (SIGSTOP)"), [this] { freeze(true); });
        addAct(QStringLiteral("Unfreeze"), QStringLiteral("Resume the app (SIGCONT)"), [this] { freeze(false); });
        addAct(QStringLiteral("Lower priority"), QStringLiteral("renice +10 (nicer)"), [this] { renice(10); });
        addAct(QStringLiteral("Raise priority"), QStringLiteral("renice -5 (needs root; asks through pkexec)"), [this] { renice(-5); });
        addAct(QStringLiteral("Restart"), QStringLiteral("End and start the app again"), [this] { restartSelected(); });
        addAct(QStringLiteral("End task"), QStringLiteral("Stop the selected app (system rows are protected)"), [this] { endSelected(); });
        addAct(QStringLiteral("Protect"), QStringLiteral("Never auto-trim or end this app"), [this] { toggleProtect(); });
        addAct(QStringLiteral("Pin to top"), QStringLiteral("Keep this app's rows at the top"), [this] { togglePin(); });
        pv->addLayout(actRow);

        auto *volRow = new QHBoxLayout;
        auto *volTitle = new QLabel(QStringLiteral("Per-app volume"));
        volSlider = new QSlider(Qt::Horizontal);
        volSlider->setRange(0, 100);
        volSlider->setValue(100);
        volSlider->setFixedWidth(220);
        volLabel = new QLabel(QStringLiteral("Select an app row"));
        volRow->addWidget(volTitle);
        volRow->addWidget(volSlider);
        volRow->addWidget(volLabel);
        volRow->addStretch(1);
        pv->addLayout(volRow);
        outer->addWidget(procBox, 1);

        // ── Flux Optimise ──────────────────────────────────────────────────
        auto *optBox = new QGroupBox(QStringLiteral("Flux Optimise (always-running memory care)"));
        auto *ov = new QVBoxLayout(optBox);
        auto *optRow = new QHBoxLayout;
        autoTrim = new QCheckBox(QStringLiteral("Auto trim above threshold"));
        threshold = new QComboBox();
        threshold->addItems({QStringLiteral("60"), QStringLiteral("70"), QStringLiteral("75"), QStringLiteral("80"),
                             QStringLiteral("85"), QStringLiteral("90")});
        auto *pctLabel = new QLabel(QStringLiteral("% used RAM"));
        pausedBox = new QCheckBox(QStringLiteral("Pause auto trim (saver mode)"));
        optRow->addWidget(autoTrim);
        optRow->addWidget(threshold);
        optRow->addWidget(pctLabel);
        optRow->addSpacing(16);
        optRow->addWidget(pausedBox);
        optRow->addStretch(1);
        ov->addLayout(optRow);
        optLog = new QLabel(QStringLiteral("No optimiser runs yet."));
        optLog->setWordWrap(true);
        optLog->setTextInteractionFlags(Qt::TextSelectableByMouse);
        ov->addWidget(optLog);
        outer->addWidget(optBox);

        auto *status = new QStatusBar(this);
        outer->addWidget(status);

        connect(trimBtn, &QPushButton::clicked, this, [this] { trimRam(); });
        connect(table, &QTableWidget::itemSelectionChanged, this, [this] { updateVolumeForSelection(); });
        connect(volSlider, &QSlider::sliderReleased, this, [this] { applyVolume(); });
        connect(search, &QLineEdit::textChanged, this, [this] { applyFilter(); });
        connect(table, &QTableWidget::customContextMenuRequested, this, [this](const QPoint &pos) { showMenu(pos); });
        connect(autoTrim, &QCheckBox::toggled, this, [this](bool on) { setPref(QStringLiteral("optimise.auto"), on ? QStringLiteral("true") : QStringLiteral("false")); });
        connect(pausedBox, &QCheckBox::toggled, this, [this](bool on) { setPref(QStringLiteral("optimise.paused"), on ? QStringLiteral("true") : QStringLiteral("false")); });
        connect(threshold, &QComboBox::currentTextChanged, this, [this](const QString &v) { setPref(QStringLiteral("optimise.threshold"), v); });

        loadPrefs();
        refreshAll();

        timer = new QTimer(this);
        connect(timer, &QTimer::timeout, this, [this] { refreshAll(); });
        timer->start(2000);
    }

private:
    QLabel *ramLabel = nullptr;
    QLabel *statsLabel = nullptr;
    QLabel *trimResult = nullptr;
    QLabel *summary = nullptr;
    QLabel *volLabel = nullptr;
    QLabel *optLog = nullptr;
    QProgressBar *ramBar = nullptr;
    QPushButton *trimBtn = nullptr;
    QTableWidget *table = nullptr;
    QLineEdit *search = nullptr;
    QComboBox *threshold = nullptr;
    QCheckBox *autoTrim = nullptr;
    QCheckBox *pausedBox = nullptr;
    QSlider *volSlider = nullptr;
    QTimer *timer = nullptr;
    MonitorState state;
    QMap<int, qint64> prevTicks;
    QMap<int, QString> prevStates;
    qint64 prevTimeMs = 0;
    QList<Proc> procs;

    QString prefExe() const
    {
        const QString env = qEnvironmentVariable("FLUX_PREFS_BIN");
        if (!env.isEmpty()) return env;
        if (QFileInfo::exists(QStringLiteral("/usr/local/bin/flux-prefs"))) return QStringLiteral("/usr/local/bin/flux-prefs");
        return QStringLiteral("flux-prefs");
    }

    void setPref(const QString &key, const QString &value)
    {
        QProcess::execute(prefExe(), {QStringLiteral("set"), key, value});
    }

    void loadPrefs()
    {
        const QString autoVal = runCapture(prefExe(), {QStringLiteral("get"), QStringLiteral("optimise.auto")});
        const QString thVal = runCapture(prefExe(), {QStringLiteral("get"), QStringLiteral("optimise.threshold")});
        const QString pauseVal = runCapture(prefExe(), {QStringLiteral("get"), QStringLiteral("optimise.paused")});
        {
            const QSignalBlocker b1(autoTrim), b2(pausedBox), b3(threshold);
            autoTrim->setChecked(autoVal != QLatin1String("false"));
            pausedBox->setChecked(pauseVal == QLatin1String("true"));
            if (!thVal.isEmpty()) threshold->setCurrentText(thVal);
        }
    }

    QString selectedName() const
    {
        const int row = table->currentRow();
        if (row < 0) return QString();
        QTableWidgetItem *it = table->item(row, 0);
        return it ? it->text() : QString();
    }

    int selectedPid() const
    {
        const int row = table->currentRow();
        if (row < 0) return 0;
        QTableWidgetItem *it = table->item(row, 1);
        return it ? it->text().toInt() : 0;
    }

    void refreshAll()
    {
        refreshHeader();
        scanProcesses();
        fillTable();
        refreshOptimiser();
    }

    void refreshHeader()
    {
        // /proc/meminfo
        double totalMiB = 0, usedMiB = 0, cacheMiB = 0;
        const QStringList lines = readFile(QStringLiteral("/proc/meminfo")).split('\n');
        double memTotal = 0, memFree = 0, buffers = 0, cached = 0, sreclaim = 0;
        for (const QString &line : lines) {
            const QStringList p = line.simplified().split(' ');
            if (p.size() < 2) continue;
            const double v = p[1].toDouble();
            if (p[0] == QLatin1String("MemTotal:")) memTotal = v;
            else if (p[0] == QLatin1String("MemFree:")) memFree = v;
            else if (p[0] == QLatin1String("Buffers:")) buffers = v;
            else if (p[0] == QLatin1String("Cached:")) cached = v;
            else if (p[0] == QLatin1String("SReclaimable:")) sreclaim = v;
        }
        totalMiB = memTotal / 1024.0;
        usedMiB = qMax(0.0, memTotal - memFree - buffers - cached - sreclaim) / 1024.0;
        cacheMiB = cached / 1024.0;
        // zram ratio
        QString zram = QStringLiteral("zram idle");
        const QString mm = readFile(QStringLiteral("/sys/block/zram0/mm_stat")).simplified();
        if (!mm.isEmpty()) {
            const QStringList p = mm.split(' ');
            if (p.size() >= 2) {
                const double orig = p[0].toDouble(), compr = p[1].toDouble();
                if (compr > 0) zram = QStringLiteral("zram %1x").arg(orig / compr, 0, 'f', 1);
            }
        }
        const int pct = totalMiB > 0 ? int((usedMiB * 100.0 / totalMiB) + 0.5) : 0;
        ramBar->setValue(qBound(0, pct, 100));
        ramLabel->setText(QStringLiteral("RAM %1 / %2 MiB  (%3%)   cache %4 MiB   %5")
                              .arg(int(usedMiB)).arg(int(totalMiB)).arg(pct).arg(int(cacheMiB)).arg(zram));

        const QString loadavg = readFile(QStringLiteral("/proc/loadavg")).simplified().split(' ').value(0);
        double tempC = 0.0;
        const QDir thermal(QStringLiteral("/sys/class/thermal"));
        for (const QString &entry : thermal.entryList({QStringLiteral("thermal_zone*")}, QDir::Dirs)) {
            const QString t = readFile(thermal.filePath(entry + QStringLiteral("/temp"))).trimmed();
            if (!t.isEmpty()) {
                const double v = t.toDouble();
                if (v > tempC) tempC = v;
            }
        }
        if (tempC > 1000.0) tempC /= 1000.0;
        const QString up = readFile(QStringLiteral("/proc/uptime")).simplified().split(' ').value(0);
        const int upSec = int(up.toDouble());
        const QString upText = QStringLiteral("%1h %2m").arg(upSec / 3600).arg((upSec % 3600) / 60);
        statsLabel->setText(QStringLiteral("CPU load %1   Temp %2 C   Uptime %3")
                                .arg(loadavg.isEmpty() ? QStringLiteral("--") : loadavg)
                                .arg(tempC > 0 ? QString::number(tempC, 'f', 0) : QStringLiteral("--"),
                                     upText));
    }

    void scanProcesses()
    {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        const double elapsedSec = qMax(0.05, double(now - prevTimeMs) / 1000.0);
        prevTimeMs = now;
        const double ticksPerSec = double(sysconf(_SC_CLK_TCK));
        const double pageMiB = double(sysconf(_SC_PAGESIZE)) / (1024.0 * 1024.0);
        const QDir proc(QStringLiteral("/proc"));
        QList<Proc> found;
        QMap<int, qint64> newTicks;
        const QStringList entries = proc.entryList(QDir::Dirs | QDir::NoDotAndDotDot);
        for (const QString &entry : entries) {
            bool ok = false;
            const int pid = entry.toInt(&ok);
            if (!ok) continue;
            const QString base = QStringLiteral("/proc/") + entry;
            const QString comm = readFile(base + QStringLiteral("/comm")).trimmed();
            if (comm.isEmpty()) continue;
            const QString statm = readFile(base + QStringLiteral("/statm")).simplified();
            Proc p;
            p.pid = pid;
            p.name = comm;
            p.rss = statm.split(' ').value(1).toDouble() * pageMiB;
            const QString stat = readFile(base + QStringLiteral("/stat"));
            const int closeParen = stat.lastIndexOf(QLatin1Char(')'));
            QString state = QStringLiteral("?");
            double cpu = 0.0;
            if (closeParen > 0 && closeParen + 2 < stat.size()) {
                const QStringList rest = stat.mid(closeParen + 2).simplified().split(' ');
                if (rest.size() > 12) {
                    state = rest[0];
                    const qint64 ticks = rest[11].toLongLong() + rest[12].toLongLong();
                    newTicks[pid] = ticks;
                    if (prevTicks.contains(pid)) {
                        const qint64 delta = ticks - prevTicks.value(pid);
                        cpu = qMax(0.0, double(delta) / ticksPerSec / elapsedSec * 100.0);
                    }
                }
            }
            p.cpu = cpu;
            p.state = state;
            const QString status = readFile(base + QStringLiteral("/status"));
            for (const QString &line : status.split('\n')) {
                if (line.startsWith(QLatin1String("Uid:"))) {
                    p.user = line.simplified().split(' ').value(1);
                    break;
                }
            }
            if (p.rss > 0.05) found.append(p);
        }
        prevTicks = newTicks;
        // Pinned apps first, then by RAM from big to small.
        std::sort(found.begin(), found.end(), [this](const Proc &a, const Proc &b) {
            const bool pa = state.pinnedApps.contains(a.name);
            const bool pb = state.pinnedApps.contains(b.name);
            if (pa != pb) return pa;
            if (qAbs(a.rss - b.rss) > 0.001) return a.rss > b.rss;
            return a.pid < b.pid;
        });
        procs = found;
    }

    void fillTable()
    {
        const QString needle = search->text().trimmed().toLower();
        table->setUpdatesEnabled(false);
        table->setRowCount(0);
        int row = 0;
        double totalRss = 0.0;
        QMap<QString, double> byApp;
        for (const Proc &p : procs) {
            totalRss += p.rss;
            byApp[p.name] += p.rss;
            if (!needle.isEmpty() && !p.name.toLower().contains(needle) && !QString::number(p.pid).contains(needle))
                continue;
            table->insertRow(row);
            QString status = state.protectedApps.contains(p.name) ? QStringLiteral("protected") : QString();
            if (p.state == QLatin1String("T")) status = status.isEmpty() ? QStringLiteral("frozen") : status + QStringLiteral(", frozen");
            if (isCritical(p.name, p.pid)) status = status.isEmpty() ? QStringLiteral("system") : status + QStringLiteral(", system");
            if (p.state == QLatin1String("Z")) status = QStringLiteral("zombie");
            table->setItem(row, 0, new QTableWidgetItem(p.name));
            table->setItem(row, 1, new QTableWidgetItem(QString::number(p.pid)));
            table->setItem(row, 2, new QTableWidgetItem(QString::number(p.rss, 'f', 1)));
            table->setItem(row, 3, new QTableWidgetItem(QString::number(p.cpu, 'f', 1)));
            table->setItem(row, 4, new QTableWidgetItem(status.isEmpty() ? QStringLiteral("running") : status));
            table->setItem(row, 5, new QTableWidgetItem(p.user));
            ++row;
        }
        table->setUpdatesEnabled(true);
        // Summary of the top groups by RAM.
        QList<QPair<QString, double>> groups;
        for (auto it = byApp.constBegin(); it != byApp.constEnd(); ++it)
            groups.append({it.key(), it.value()});
        std::sort(groups.begin(), groups.end(), [](const auto &a, const auto &b) { return a.second > b.second; });
        QStringList top;
        for (int i = 0; i < groups.size() && i < 4; ++i)
            top << QStringLiteral("%1 %2M").arg(groups[i].first).arg(int(groups[i].second));
        summary->setText(QStringLiteral("%1 rows   total %2 MiB   top: %3")
                             .arg(row).arg(int(totalRss)).arg(top.join(QStringLiteral(", "))));
    }

    void applyFilter() { fillTable(); }

    void refreshOptimiser()
    {
        const QString logPath = stateDir() + QStringLiteral("/optimise.log");
        const QStringList lines = readFile(logPath).split('\n', Qt::SkipEmptyParts);
        if (lines.isEmpty()) {
            optLog->setText(QStringLiteral("No optimiser runs yet. Auto trim runs every 15 seconds when RAM passes the threshold."));
            return;
        }
        QStringList recent;
        for (int i = lines.size() - 1; i >= 0 && recent.size() < 4; --i) {
            const QStringList f = lines[i].split('\t');
            if (f.size() < 5) continue;
            if (f[1] == QLatin1String("trim"))
                recent << QStringLiteral("%1  trim: freed %2 MB, used %3 MB").arg(f[0], f[2], f[3]);
            else
                recent << QStringLiteral("%1  %2: %3").arg(f[0], f[1], f[4]);
        }
        const QString last = runCapture(QStringLiteral("/usr/local/bin/flux-optimise"), {QStringLiteral("status")});
        Q_UNUSED(last);
        optLog->setText(QStringLiteral("Recent runs:\n") + recent.join(QStringLiteral("\n")));
    }

    void trimRam()
    {
        trimResult->setText(QStringLiteral("Trimming RAM safely..."));
        QApplication::processEvents();
        QString out;
        const bool root = (geteuid() == 0);
        if (root) {
            out = runCapture(QStringLiteral("/usr/local/bin/flux-optimise"), {QStringLiteral("trim")}, 15000);
        } else if (QFileInfo::exists(QStringLiteral("/usr/bin/pkexec"))) {
            out = runCapture(QStringLiteral("/usr/bin/pkexec"), {QStringLiteral("/usr/local/bin/flux-optimise"), QStringLiteral("trim")}, 20000);
        } else {
            out = runCapture(QStringLiteral("/usr/local/bin/flux-optimise"), {QStringLiteral("trim")}, 15000);
        }
        if (out.isEmpty()) out = QStringLiteral("Trim needs admin rights. It runs from the Flux Optimise service as root.");
        trimResult->setText(out);
        refreshAll();
    }

    void freeze(bool stop)
    {
        const int pid = selectedPid();
        if (pid <= 0) return;
        const QString name = selectedName();
        if (!stop && isCritical(name, pid)) return;
        QProcess::execute(QStringLiteral("kill"), {stop ? QStringLiteral("-STOP") : QStringLiteral("-CONT"), QString::number(pid)});
        refreshAll();
    }

    void renice(int delta)
    {
        const int pid = selectedPid();
        if (pid <= 0) return;
        const QStringList args = {QStringLiteral("-n"), QString::number(delta), QStringLiteral("-p"), QString::number(pid)};
        if (delta < 0 && geteuid() != 0 && QFileInfo::exists(QStringLiteral("/usr/bin/pkexec"))) {
            QStringList pk = {QStringLiteral("renice")};
            pk << args;
            QProcess::execute(QStringLiteral("/usr/bin/pkexec"), pk);
        } else {
            QProcess::execute(QStringLiteral("renice"), args);
        }
        refreshAll();
    }

    void restartSelected()
    {
        const int pid = selectedPid();
        if (pid <= 0 || isCritical(selectedName(), pid)) return;
        const QString cmdline = readFile(QStringLiteral("/proc/") + QString::number(pid) + QStringLiteral("/cmdline"));
        const QStringList parts = cmdline.split(QChar('\0'), Qt::SkipEmptyParts);
        if (parts.isEmpty()) return;
        const QString exe = parts.takeFirst();
        QProcess::execute(QStringLiteral("kill"), {QStringLiteral("-TERM"), QString::number(pid)});
        QProcess::startDetached(exe, parts);
        refreshAll();
    }

    void endSelected()
    {
        const int pid = selectedPid();
        if (pid <= 0) return;
        const QString name = selectedName();
        if (isCritical(name, pid) || state.protectedApps.contains(name)) return;
        QProcess::execute(QStringLiteral("kill"), {QStringLiteral("-TERM"), QString::number(pid)});
        refreshAll();
    }

    void toggleProtect()
    {
        const QString name = selectedName();
        if (name.isEmpty() || isCritical(name, selectedPid())) return;
        if (state.protectedApps.contains(name)) state.protectedApps.removeAll(name);
        else state.protectedApps.append(name);
        saveState(state);
        fillTable();
    }

    void togglePin()
    {
        const QString name = selectedName();
        if (name.isEmpty()) return;
        if (state.pinnedApps.contains(name)) state.pinnedApps.removeAll(name);
        else state.pinnedApps.append(name);
        saveState(state);
        scanProcesses();
        fillTable();
    }

    void showMenu(const QPoint &pos)
    {
        if (table->currentRow() < 0) return;
        QMenu menu(this);
        const QString name = selectedName();
        const int pid = selectedPid();
        const bool locked = isCritical(name, pid);
        QAction *aFreeze = menu.addAction(QStringLiteral("Freeze"));
        QAction *aUnfreeze = menu.addAction(QStringLiteral("Unfreeze"));
        QAction *aLower = menu.addAction(QStringLiteral("Lower priority (+10)"));
        QAction *aRaise = menu.addAction(QStringLiteral("Raise priority (-5)"));
        menu.addSeparator();
        QAction *aRestart = menu.addAction(QStringLiteral("Restart"));
        QAction *aEnd = menu.addAction(QStringLiteral("End task"));
        QAction *aProtect = menu.addAction(state.protectedApps.contains(name) ? QStringLiteral("Unprotect") : QStringLiteral("Protect (never auto-trim)"));
        QAction *aPin = menu.addAction(state.pinnedApps.contains(name) ? QStringLiteral("Unpin from top") : QStringLiteral("Pin to top"));
        aRestart->setEnabled(!locked);
        aEnd->setEnabled(!locked && !state.protectedApps.contains(name));
        aEnd->setToolTip(locked ? QStringLiteral("System-critical row: it cannot be ended here") : QString());
        QAction *chosen = menu.exec(table->viewport()->mapToGlobal(pos));
        if (chosen == aFreeze) freeze(true);
        else if (chosen == aUnfreeze) freeze(false);
        else if (chosen == aLower) renice(10);
        else if (chosen == aRaise) renice(-5);
        else if (chosen == aRestart) restartSelected();
        else if (chosen == aEnd) endSelected();
        else if (chosen == aProtect) toggleProtect();
        else if (chosen == aPin) togglePin();
    }

    // ── Per-app volume through PipeWire (pactl) ───────────────────────────
    int findSinkInput(const QString &appName) const
    {
        if (appName.isEmpty()) return -1;
        const QString out = runCapture(QStringLiteral("pactl"), {QStringLiteral("list"), QStringLiteral("sink-inputs")});
        if (out.isEmpty()) return -1;
        int current = -1;
        bool matched = false;
        const QString needle = appName.toLower();
        for (const QString &line : out.split('\n')) {
            const QString t = line.trimmed();
            if (t.startsWith(QLatin1String("Sink Input #"))) {
                if (current >= 0 && matched) return current;
                current = t.mid(QStringLiteral("Sink Input #").size()).toInt();
                matched = false;
            } else if (t.startsWith(QLatin1String("application.process.binary")) ||
                       t.startsWith(QLatin1String("application.name"))) {
                const QString val = t.section('=', 1).trimmed().remove('"').toLower();
                if (val.contains(needle) || needle.contains(val)) matched = true;
            }
        }
        return (current >= 0 && matched) ? current : -1;
    }

    void updateVolumeForSelection()
    {
        const QString name = selectedName();
        if (name.isEmpty()) { volLabel->setText(QStringLiteral("Select an app row")); return; }
        const int idx = findSinkInput(name);
        if (idx < 0) {
            volLabel->setText(QStringLiteral("%1: no audio stream").arg(name));
            return;
        }
        const QString info = runCapture(QStringLiteral("pactl"), {QStringLiteral("get-sink-input-volume"), QString::number(idx)});
        const int pctPos = info.indexOf('%');
        if (pctPos > 0) {
            const QStringList words = info.left(pctPos).simplified().split(' ');
            const int pct = words.value(words.size() - 1).toInt();
            if (pct >= 0 && pct <= 100) {
                const QSignalBlocker b(volSlider);
                volSlider->setValue(pct);
            }
        }
        volLabel->setText(QStringLiteral("%1  (stream %2)").arg(name).arg(idx));
    }

    void applyVolume()
    {
        const QString name = selectedName();
        const int idx = findSinkInput(name);
        if (idx < 0) { volLabel->setText(QStringLiteral("%1: no audio stream").arg(name)); return; }
        QProcess::execute(QStringLiteral("pactl"), {QStringLiteral("set-sink-input-volume"), QString::number(idx),
                                                    QStringLiteral("%1%").arg(volSlider->value())});
        updateVolumeForSelection();
    }
};

} // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("flux-monitor"));
    QApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QApplication::setOrganizationName(QStringLiteral("Flux"));
    app.setDesktopFileName(QStringLiteral("flux-monitor"));
    if (QApplication::arguments().contains(QStringLiteral("--version"))) {
        QTextStream(stdout) << "flux-monitor 0.1.0\n";
        return 0;
    }
    flux::theme::apply(app, QStringLiteral("monitor"));
    MonitorWindow w;
    w.show();
    return app.exec();
}
