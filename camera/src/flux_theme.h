#pragma once
// Flux shared theme reader for Qt Widgets apps.
// Reads ~/.config/flux/theme.json (written by flux-theme / Flux Settings),
// applies a palette and style sheet, and repaints when the file changes.
#include <QApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPalette>
#include <QPointer>
#include <QString>
#include <QTimer>
#include <QWidget>
#include <QColor>
#include <QIODevice>
#include <QObject>

namespace flux::theme {

struct Colors {
    QString background = QStringLiteral("#101624");
    QString surface = QStringLiteral("#161e30");
    QString surfaceHigh = QStringLiteral("#1e2840");
    QString border = QStringLiteral("#1a2437");
    QString text = QStringLiteral("#eaf0fb");
    QString subtext = QStringLiteral("#aab8d4");
    QString muted = QStringLiteral("#7f8db0");
    QString accent = QStringLiteral("#6ea8ff");
    QString accent2 = QStringLiteral("#8b7cf6");
    QString onAccent = QStringLiteral("#0c1220");
    double panelOpacity = 0.94;
    int radius = 20;
    int barHeight = 44;
    int blur = 0;
    double fontScale = 1.0;
    bool animation = false;
    bool touchMode = false;
    bool widgets = true;
    QString mode = QStringLiteral("dark");
};

inline QString configPath()
{
    QString base = qEnvironmentVariable("XDG_CONFIG_HOME");
    if (base.isEmpty()) base = QDir::homePath() + QStringLiteral("/.config");
    return base + QStringLiteral("/flux/theme.json");
}

inline Colors load(const QString &app = QString())
{
    Colors c;
    QFile f(configPath());
    if (!f.open(QIODevice::ReadOnly)) return c;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    if (o.isEmpty()) return c;
    QJsonObject cols = o.value(QStringLiteral("colors")).toObject();
    // Per-app theme: apps[app] holds a full colour set when pinned to a preset.
    if (!app.isEmpty()) {
        const QJsonObject apps = o.value(QStringLiteral("apps")).toObject();
        const QJsonObject mine = apps.value(app).toObject();
        if (!mine.isEmpty()) cols = mine;
    }
    auto col = [&](const char *key, const QString &fallback) {
        const QString v = cols.value(QLatin1String(key)).toString();
        return v.isEmpty() ? fallback : v;
    };
    c.background = col("background", c.background);
    c.surface = col("surface", c.surface);
    c.surfaceHigh = col("surface_high", c.surfaceHigh);
    c.border = col("border", c.border);
    c.text = col("text", c.text);
    c.subtext = col("subtext", c.subtext);
    c.muted = col("muted", c.muted);
    c.accent = col("accent", c.accent);
    c.accent2 = col("accent2", c.accent2);
    c.onAccent = col("on_accent", c.onAccent);
    c.panelOpacity = o.value(QStringLiteral("panel_opacity")).toDouble(c.panelOpacity);
    c.radius = o.value(QStringLiteral("radius")).toInt(c.radius);
    c.barHeight = o.value(QStringLiteral("bar_height")).toInt(c.barHeight);
    c.blur = o.value(QStringLiteral("blur")).toInt(0);
    if (c.blur < 0 || c.blur > 100) c.blur = 0;
    c.fontScale = o.value(QStringLiteral("font_scale")).toDouble(c.fontScale);
    c.animation = o.value(QStringLiteral("animation")).toBool(c.animation);
    c.touchMode = o.value(QStringLiteral("touch_mode")).toBool(c.touchMode);
    c.widgets = o.value(QStringLiteral("widgets")).toBool(true);
    c.mode = o.value(QStringLiteral("mode")).toString(c.mode);
    if (c.fontScale < 0.8 || c.fontScale > 1.5) c.fontScale = 1.0;
    if (c.radius < 0 || c.radius > 40) c.radius = 20;
    return c;
}

inline QString styleSheet(const QString &app = QString())
{
    const Colors c = load(app);
    const int scale = c.fontScale;
    auto fs = [scale](int px) { return QString::number(qMax(8, int(px * scale + 0.5))); };
    const int btnH = c.touchMode ? 48 : 40;
    const QString r = QString::number(qMax(0, c.radius - 4));
    QString s;
    s += QStringLiteral("QMainWindow, QWidget { background:%1; color:%2; font-family:'JetBrainsMono Nerd Font','DejaVu Sans'; font-size:%3px; }")
             .arg(c.background, c.text, fs(13));
    s += QStringLiteral("QLineEdit, QPlainTextEdit, QTextBrowser, QListWidget, QComboBox { background:%1; color:%2; border:1px solid %3; border-radius:%4px; padding:7px; font-size:%5px; selection-background-color:%6; selection-color:%7; }")
             .arg(c.surface, c.text, c.border, r, fs(14), c.accent, c.onAccent);
    s += QStringLiteral("QPushButton, QToolButton { background:%1; color:%2; border:1px solid %3; border-radius:%4px; padding:10px 14px; min-height:%5px; font-size:%6px; }")
             .arg(c.surfaceHigh, c.text, c.border, r, QString::number(btnH - 14), fs(14));
    s += QStringLiteral("QPushButton:hover, QToolButton:hover { border-color:%1; background:%2; }")
             .arg(c.accent, c.surface);
    s += QStringLiteral("QPushButton:default, QPushButton:focus { border:1px solid %1; }").arg(c.accent);
    s += QStringLiteral("QLabel { color:%1; background:transparent; }").arg(c.subtext);
    s += QStringLiteral("QGroupBox { border:1px solid %1; border-radius:%2px; margin-top:12px; padding-top:10px; font-weight:600; color:%3; } QGroupBox::title { subcontrol-origin:margin; left:10px; padding:0 6px; }")
             .arg(c.border, r, c.text);
    s += QStringLiteral("QTabWidget::pane { border:1px solid %1; border-radius:%2px; } QTabBar::tab { background:%3; color:%4; padding:%5px 14px; border-top-left-radius:%2px; border-top-right-radius:%2px; } QTabBar::tab:selected { background:%6; color:%7; }")
             .arg(c.border, r, c.surface, c.subtext, c.touchMode ? QStringLiteral("13") : QStringLiteral("10"), c.accent, c.onAccent);
    s += QStringLiteral("QCheckBox, QRadioButton { color:%1; spacing:8px; } QMenu { background:%2; color:%3; border:1px solid %4; } QMenu::item:selected { background:%5; color:%6; } QStatusBar { color:%7; }")
             .arg(c.text, c.surface, c.text, c.border, c.accent, c.onAccent, c.subtext);
    s += QStringLiteral("QListWidget::item { padding:%1px 6px; } QListWidget::item:selected { background:%2; color:%3; }")
             .arg(c.touchMode ? QStringLiteral("11") : QStringLiteral("7"), c.accent, c.onAccent);
    if (app == QLatin1String("red")) {
        s += QStringLiteral("QGroupBox { color:%1; } QPushButton { border-color:%1; }").arg(c.accent);
    }
    if (app == QLatin1String("settings")) {
        s += QStringLiteral("QTabBar::tab:selected { background:%1; color:%2; }").arg(c.accent, c.onAccent);
    }
    return s;
}

inline void applyPalette(QApplication &app, const QString &appName = QString())
{
    const Colors c = load(appName);
    QPalette p;
    p.setColor(QPalette::Window, QColor(c.background));
    p.setColor(QPalette::WindowText, QColor(c.text));
    p.setColor(QPalette::Base, QColor(c.surface));
    p.setColor(QPalette::AlternateBase, QColor(c.surfaceHigh));
    p.setColor(QPalette::Text, QColor(c.text));
    p.setColor(QPalette::Button, QColor(c.surfaceHigh));
    p.setColor(QPalette::ButtonText, QColor(c.text));
    p.setColor(QPalette::Highlight, QColor(c.accent));
    p.setColor(QPalette::HighlightedText, QColor(c.onAccent));
    p.setColor(QPalette::PlaceholderText, QColor(c.muted));
    p.setColor(QPalette::ToolTipBase, QColor(c.surfaceHigh));
    p.setColor(QPalette::ToolTipText, QColor(c.text));
    p.setColor(QPalette::Disabled, QPalette::Text, QColor(c.muted));
    p.setColor(QPalette::Disabled, QPalette::ButtonText, QColor(c.muted));
    app.setPalette(p);
}

inline void apply(QApplication &app, const QString &appName)
{
    applyPalette(app, appName);
    app.setStyleSheet(styleSheet(appName));
    if (app.property("fluxThemeWatcher").toBool()) return;
    app.setProperty("fluxThemeWatcher", true);
    const QString path = configPath();
    auto *watcher = new QFileSystemWatcher(&app);
    watcher->addPath(path);
    watcher->addPath(QFileInfo(path).absolutePath());
    auto refresh = [&app, appName]() {
        applyPalette(app, appName);
        app.setStyleSheet(styleSheet(appName));
        const auto widgets = QApplication::topLevelWidgets();
        for (QWidget *w : widgets) {
            if (w) { w->update(); w->repaint(); }
        }
    };
    QObject::connect(watcher, &QFileSystemWatcher::fileChanged, &app, [watcher, path, refresh, &app]() {
        if (!watcher->files().contains(path) && QFileInfo::exists(path)) watcher->addPath(path);
        QTimer::singleShot(120, &app, refresh);
    });
    QObject::connect(watcher, &QFileSystemWatcher::directoryChanged, &app, [watcher, path, refresh, &app]() {
        if (QFileInfo::exists(path) && !watcher->files().contains(path)) watcher->addPath(path);
        QTimer::singleShot(120, &app, refresh);
    });
}

inline QString color(const QString &key)
{
    const Colors c = load();
    if (key == QLatin1String("accent")) return c.accent;
    if (key == QLatin1String("accent2")) return c.accent2;
    if (key == QLatin1String("surface")) return c.surface;
    if (key == QLatin1String("surfaceHigh")) return c.surfaceHigh;
    if (key == QLatin1String("border")) return c.border;
    if (key == QLatin1String("text")) return c.text;
    if (key == QLatin1String("subtext")) return c.subtext;
    return c.background;
}

inline int px(int base)
{
    const Colors c = load();
    return int(base * c.fontScale + 0.5);
}

} // namespace flux::theme
