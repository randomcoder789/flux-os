#include "ui/slideshow.h"
#include "ui/slideview.h"
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QPaintEvent>

namespace flux::ui {

Slideshow::Slideshow(QWidget *parent) : QWidget(parent)
{
    setWindowTitle(QStringLiteral("Flux Office Slideshow"));
    setFocusPolicy(Qt::StrongFocus);
    setStyleSheet(QStringLiteral("background: black;"));
}

void Slideshow::start(flux::pptx::Deck *deck, int fromSlide)
{
    m_deck = deck;
    m_index = deck && !deck->slides.isEmpty() ? qBound(0, fromSlide, deck->slides.size() - 1) : 0;
    setWindowFlags(Qt::Window | Qt::FramelessWindowHint);
    showFullScreen();
    raise();
    setFocus();
    update();
}

void Slideshow::paintEvent(QPaintEvent *event)
{
    Q_UNUSED(event);
    QPainter p(this);
    p.fillRect(rect(), Qt::black);
    if (!m_deck || m_index < 0 || m_index >= m_deck->slides.size()) return;
    double aspect = m_deck->heightEmu > 0 ? double(m_deck->widthEmu) / double(m_deck->heightEmu) : (16.0 / 9.0);
    double availW = width(), availH = height();
    if (availW / availH > aspect) availW = availH * aspect; else availH = availW / aspect;
    QRectF target((width() - availW) / 2.0, (height() - availH) / 2.0, availW, availH);
    paintSlide(p, m_deck->slides[m_index], target);
}

void Slideshow::keyPressEvent(QKeyEvent *event)
{
    if (event->key() == Qt::Key_Escape) { close(); return; }
    if (event->key() == Qt::Key_Left || event->key() == Qt::Key_PageUp || event->key() == Qt::Key_Backspace) {
        if (m_index > 0) { --m_index; update(); }
        return;
    }
    if (event->key() == Qt::Key_Right || event->key() == Qt::Key_PageDown || event->key() == Qt::Key_Space
        || event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter) {
        if (m_deck && m_index + 1 < m_deck->slides.size()) { ++m_index; update(); }
        return;
    }
    QWidget::keyPressEvent(event);
}

void Slideshow::mousePressEvent(QMouseEvent *event)
{
    if (event->position().x() < width() / 3.0) {
        if (m_index > 0) { --m_index; update(); }
    } else {
        if (m_deck && m_index + 1 < m_deck->slides.size()) { ++m_index; update(); }
    }
}

} // namespace flux::ui
