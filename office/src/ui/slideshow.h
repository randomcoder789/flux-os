#pragma once
#include "pptx/model.h"
#include <QWidget>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPaintEvent>

namespace flux::ui {

class Slideshow : public QWidget {
    Q_OBJECT
public:
    explicit Slideshow(QWidget *parent = nullptr);
    void start(flux::pptx::Deck *deck, int fromSlide);
protected:
    void paintEvent(QPaintEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
private:
    flux::pptx::Deck *m_deck = nullptr;
    int m_index = 0;
};

} // namespace flux::ui
