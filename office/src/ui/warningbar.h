#pragma once
#include <QLabel>
#include <QString>
#include <QWidget>

namespace flux::ui {

class WarningBar : public QLabel {
    Q_OBJECT
public:
    explicit WarningBar(QWidget *parent = nullptr);
    void showWarning(const QString &text);
    void showInfo(const QString &text);
    void clearMessage();
};

} // namespace flux::ui
