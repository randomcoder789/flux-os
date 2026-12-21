#include "ui/slideview.h"
#include <QInputDialog>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QPainterPath>
#include <QColor>
#include <QFont>
#include <QPaintEvent>
#include <QPen>
#include <QString>
#include <cmath>

namespace flux::ui {

void paintSlide(QPainter &p, const flux::pptx::Slide &slide, const QRectF &target, int selectedShape)
{
    p.save();
    p.setRenderHint(QPainter::Antialiasing, true);
    QColor bg(slide.background);
    if (!bg.isValid()) bg = Qt::white;
    p.fillRect(target, bg);
    for (int i = 0; i < slide.shapes.size(); ++i) {
        const flux::pptx::Shape &s = slide.shapes[i];
        QRectF r(target.x() + s.x * target.width(), target.y() + s.y * target.height(),
                 s.w * target.width(), s.h * target.height());
        QPen pen(QColor(s.stroke.isEmpty() ? QStringLiteral("#333333") : s.stroke));
        pen.setWidthF(qMax(1.0, target.width() / 800.0));
        p.setPen(pen);
        QColor fill(s.fill);
        if (!fill.isValid()) fill = Qt::white;
        if (s.kind == flux::pptx::Shape::Ellipse) {
            p.setBrush(fill); p.drawEllipse(r);
        } else if (s.kind == flux::pptx::Shape::Rect) {
            p.setBrush(fill); p.drawRect(r);
        } else if (s.kind == flux::pptx::Shape::Line) {
            p.drawLine(r.topLeft(), r.bottomRight());
        } else {
            p.setBrush(Qt::NoBrush);
            QFont f(QStringLiteral("DejaVu Sans"));
            f.setPixelSize(qMax(6, int(s.fontSize * target.height() / 540.0)));
            f.setBold(s.bold);
            p.setFont(f);
            p.setPen(QColor(0x11, 0x11, 0x11));
            p.drawText(r, Qt::TextWordWrap | Qt::AlignLeft | Qt::AlignTop, s.text);
        }
        if (i == selectedShape) {
            QPen sel(QColor(0x25, 0x63, 0xeb));
            sel.setWidthF(2.0);
            p.setPen(sel); p.setBrush(Qt::NoBrush);
            p.drawRect(r.adjusted(-2, -2, 2, 2));
        }
    }
    p.restore();
}

SlideView::SlideView(QWidget *parent) : QWidget(parent)
{
    setMinimumSize(400, 260);
    setFocusPolicy(Qt::StrongFocus);
    setMouseTracking(true);
}

void SlideView::setDeck(flux::pptx::Deck *deck)
{
    m_deck = deck;
    m_slide = 0; m_selected = -1;
    update();
}

void SlideView::setReadOnly(bool readOnly)
{
    m_readOnly = readOnly;
    update();
}

void SlideView::reload()
{
    if (m_deck && m_slide >= m_deck->slides.size()) m_slide = qMax(0, m_deck->slides.size() - 1);
    m_selected = -1;
    update();
}

void SlideView::setCurrentSlide(int index)
{
    if (!m_deck || index < 0 || index >= m_deck->slides.size()) return;
    m_slide = index; m_selected = -1; update();
}

QRectF SlideView::slideRect() const
{
    double aspect = (m_deck && m_deck->heightEmu > 0) ? double(m_deck->widthEmu) / double(m_deck->heightEmu) : (16.0 / 9.0);
    double availW = width() - 32, availH = height() - 32;
    if (availW / availH > aspect) availW = availH * aspect; else availH = availW / aspect;
    return QRectF((width() - availW) / 2.0, (height() - availH) / 2.0, availW, availH);
}

int SlideView::shapeAt(const QPointF &pos) const
{
    if (!m_deck || m_slide < 0 || m_slide >= m_deck->slides.size()) return -1;
    QRectF target = slideRect();
    const auto &shapes = m_deck->slides[m_slide].shapes;
    for (int i = shapes.size() - 1; i >= 0; --i) {
        const auto &s = shapes[i];
        QRectF r(target.x() + s.x * target.width(), target.y() + s.y * target.height(),
                 s.w * target.width(), s.h * target.height());
        if (r.contains(pos)) return i;
    }
    return -1;
}

void SlideView::paintEvent(QPaintEvent *event)
{
    Q_UNUSED(event);
    QPainter p(this);
    p.fillRect(rect(), QColor(0x2b, 0x2b, 0x2b));
    if (!m_deck || m_slide < 0 || m_slide >= m_deck->slides.size()) {
        p.setPen(Qt::white);
        p.drawText(rect(), Qt::AlignCenter, QStringLiteral("No slides. Use New > New Slide Deck."));
        return;
    }
    paintSlide(p, m_deck->slides[m_slide], slideRect(), m_selected);
    p.setPen(Qt::white);
    p.drawText(QRectF(12, height() - 30, width() - 24, 24), Qt::AlignHCenter,
               QStringLiteral("Slide %1 of %2  •  double-click a shape to edit text").arg(m_slide + 1).arg(m_deck->slides.size()));
}

void SlideView::mousePressEvent(QMouseEvent *event)
{
    setFocus();
    int hit = shapeAt(event->position());
    m_selected = hit;
    if (hit >= 0 && !m_readOnly) {
        m_dragging = true;
        QRectF target = slideRect();
        const auto &s = m_deck->slides[m_slide].shapes[hit];
        QPointF shapeTL(target.x() + s.x * target.width(), target.y() + s.y * target.height());
        m_dragOffset = event->position() - shapeTL;
    }
    update();
}

void SlideView::mouseMoveEvent(QMouseEvent *event)
{
    if (!m_dragging || m_readOnly || m_selected < 0 || !m_deck) return;
    QRectF target = slideRect();
    auto &s = m_deck->slides[m_slide].shapes[m_selected];
    double nx = (event->position().x() - m_dragOffset.x() - target.x()) / qMax(1.0, target.width());
    double ny = (event->position().y() - m_dragOffset.y() - target.y()) / qMax(1.0, target.height());
    nx = qBound(0.0, nx, qMax(0.0, 1.0 - s.w));
    ny = qBound(0.0, ny, qMax(0.0, 1.0 - s.h));
    if (std::fabs(nx - s.x) > 1e-6 || std::fabs(ny - s.y) > 1e-6) {
        s.x = nx; s.y = ny;
        m_deck->dirty = true;
        emit modified();
        update();
    }
}

void SlideView::mouseReleaseEvent(QMouseEvent *event)
{
    Q_UNUSED(event);
    m_dragging = false;
}

void SlideView::mouseDoubleClickEvent(QMouseEvent *event)
{
    if (m_readOnly || !m_deck) return;
    int hit = shapeAt(event->position());
    if (hit < 0) return;
    m_selected = hit;
    auto &s = m_deck->slides[m_slide].shapes[hit];
    if (s.kind == flux::pptx::Shape::Text || s.kind == flux::pptx::Shape::Rect || s.kind == flux::pptx::Shape::Ellipse) {
        bool ok = false;
        QString text = QInputDialog::getMultiLineText(this, QStringLiteral("Flux Office"), QStringLiteral("Shape text:"), s.text, &ok);
        if (ok && text != s.text) {
            s.text = text;
            if (s.kind != flux::pptx::Shape::Text) s.kind = flux::pptx::Shape::Text;
            m_deck->dirty = true;
            emit modified(); update();
        }
    }
}

void SlideView::keyPressEvent(QKeyEvent *event)
{
    if (!m_deck || m_deck->slides.isEmpty()) { QWidget::keyPressEvent(event); return; }
    if (event->key() == Qt::Key_Left || event->key() == Qt::Key_PageUp) { setCurrentSlide(qMax(0, m_slide - 1)); return; }
    if (event->key() == Qt::Key_Right || event->key() == Qt::Key_PageDown) { setCurrentSlide(qMin(m_deck->slides.size() - 1, m_slide + 1)); return; }
    if (event->key() == Qt::Key_F5) { emit slideshowRequested(m_slide); return; }
    if ((event->key() == Qt::Key_Delete || event->key() == Qt::Key_Backspace) && !m_readOnly && m_selected >= 0) {
        m_deck->slides[m_slide].shapes.removeAt(m_selected);
        m_selected = -1; m_deck->dirty = true; emit modified(); update(); return;
    }
    if (event->key() == Qt::Key_N && !m_readOnly) {
        flux::pptx::Shape s;
        s.kind = flux::pptx::Shape::Text; s.x = 0.2; s.y = 0.2; s.w = 0.5; s.h = 0.15; s.text = QStringLiteral("New text");
        m_deck->slides[m_slide].shapes << s;
        m_selected = m_deck->slides[m_slide].shapes.size() - 1;
        m_deck->dirty = true; emit modified(); update(); return;
    }
    if (event->key() == Qt::Key_B && !m_readOnly) {
        flux::pptx::Shape s;
        s.kind = flux::pptx::Shape::Rect; s.x = 0.2; s.y = 0.2; s.w = 0.3; s.h = 0.2; s.fill = QStringLiteral("dbeafe"); s.text.clear();
        m_deck->slides[m_slide].shapes << s;
        m_selected = m_deck->slides[m_slide].shapes.size() - 1;
        m_deck->dirty = true; emit modified(); update(); return;
    }
    QWidget::keyPressEvent(event);
}

} // namespace flux::ui
