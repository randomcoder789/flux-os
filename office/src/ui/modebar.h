#pragma once
#include <QWidget>
#include <QPushButton>

class QPushButton;

namespace flux::ui {

class ModeBar : public QWidget {
    Q_OBJECT
public:
    explicit ModeBar(QWidget *parent = nullptr);
    void setMode(int mode);
signals:
    void modeChosen(int mode);
    void newChosen(int mode);
    void openChosen();
    void saveChosen();
    void saveAsChosen();
    void slideshowChosen();
private:
    QPushButton *m_doc = nullptr;
    QPushButton *m_sheet = nullptr;
    QPushButton *m_slides = nullptr;
    QPushButton *m_show = nullptr;
};

} // namespace flux::ui
