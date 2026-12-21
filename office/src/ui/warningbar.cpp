#include "ui/warningbar.h"
#include <QString>
#include <QWidget>

namespace flux::ui {

WarningBar::WarningBar(QWidget *parent) : QLabel(parent)
{
    setWordWrap(true);
    setMargin(8);
    setVisible(false);
}

void WarningBar::showWarning(const QString &text)
{
    setStyleSheet(QStringLiteral("QLabel { background: #fff3cd; color: #3d2f00; border: 1px solid #d9b24c; border-radius: 4px; padding: 6px; }"));
    setText(text);
    setVisible(!text.isEmpty());
}

void WarningBar::showInfo(const QString &text)
{
    setStyleSheet(QStringLiteral("QLabel { background: #e8f1ff; color: #12305a; border: 1px solid #9bbcf0; border-radius: 4px; padding: 6px; }"));
    setText(text);
    setVisible(!text.isEmpty());
}

void WarningBar::clearMessage()
{
    setText(QString());
    setVisible(false);
}

} // namespace flux::ui
