#pragma once
#include "pptx/model.h"
#include <QPointF>
#include <QRectF>
#include <QWidget>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPaintEvent>
#include <QPainter>

class QPainter;

namespace flux::ui {

void paintSlide(QPainter &p, const flux::pptx::Slide &slide, const QRectF &target, int selectedShape = -1);

class SlideView : public QWidget {
    Q_OBJECT
public:
    explicit SlideView(QWidget *parent = nullptr);
    void setDeck(flux::pptx::Deck *deck);
    void setReadOnly(bool readOnly);
    void reload();
    int currentSlide() const { return m_slide; }
    void setCurrentSlide(int index);
signals:
    void modified();
    void slideshowRequested(int fromSlide);
protected:
    void paintEvent(QPaintEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseDoubleClickEvent(QMouseEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
private:
    flux::pptx::Deck *m_deck = nullptr;
    bool m_readOnly = false;
    int m_slide = 0;
    int m_selected = -1;
    bool m_dragging = false;
    QPointF m_dragOffset;
    QRectF slideRect() const;
    int shapeAt(const QPointF &pos) const;
};

} // namespace flux::ui
