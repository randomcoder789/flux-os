#include "ui/docview.h"
#include <QFontMetricsF>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QScrollArea>
#include <QScrollBar>
#include <QColor>
#include <QFont>
#include <QPaintEvent>
#include <QResizeEvent>
#include <QString>
#include <QStringList>

namespace flux::ui {

DocView::DocView(QWidget *parent) : QWidget(parent)
{
    setFocusPolicy(Qt::StrongFocus);
    setMinimumSize(400, 300);
}

void DocView::setModel(flux::docx::DocModel *model)
{
    m_model = model;
    m_selected = 0;
    update();
}

void DocView::setReadOnly(bool readOnly)
{
    m_readOnly = readOnly;
    setFocusPolicy(readOnly ? Qt::NoFocus : Qt::StrongFocus);
    update();
}

void DocView::reload()
{
    if (m_model && m_selected >= m_model->blocks.size()) m_selected = qMax(0, m_model->blocks.size() - 1);
    update();
}

void DocView::resizeEvent(QResizeEvent *event)
{
    QWidget::resizeEvent(event);
    update();
}

void DocView::layoutPages(QPainter *painter)
{
    m_hits.clear();
    if (!m_model) { m_pageCount = 0; return; }
    const double pageW = 595.0; // A4 at 72 dpi; drawn at scale 1.
    const double pageH = 842.0;
    const double margin = 56.0;
    const double gap = 24.0;
    double y = margin;
    int page = 0;
    double x = (qMax(1, width()) - pageW) / 2.0;
    if (x < 10) x = 10;
    if (painter) {
        painter->fillRect(rect(), QColor(0x3a, 0x3a, 0x3a));
    }
    auto newPage = [&]() {
        if (painter) {
            QRectF pr(x, gap + page * (pageH + gap), pageW, pageH);
            painter->fillRect(pr, Qt::white);
            painter->setPen(QColor(0x88, 0x88, 0x88));
            painter->drawRect(pr);
        }
        ++page;
        y = margin;
    };
    newPage();
    for (int i = 0; i < m_model->blocks.size(); ++i) {
        const docx::Block &b = m_model->blocks[i];
        double blockH = 0;
        if (b.kind == docx::Block::Para) {
            QString t;
            for (const docx::Run &r : b.para.runs) t += r.text;
            QFont f(QStringLiteral("DejaVu Sans"));
            f.setPointSize(11);
            if (!b.para.runs.isEmpty() && b.para.runs.first().bold) f.setBold(true);
            if (b.para.style == QLatin1String("Heading1") || b.para.style == QLatin1String("Title")) f.setPointSize(20);
            else if (b.para.style == QLatin1String("Heading2")) f.setPointSize(15);
            QFontMetricsF fm(f);
            QRectF br = fm.boundingRect(QRectF(0, 0, pageW - 2 * margin, 10000), int(Qt::TextWordWrap), t.isEmpty() ? QStringLiteral(" ") : t);
            blockH = br.height() + 8;
            if (y + blockH > pageH - margin) newPage();
            QRectF cr(x + margin, gap + page * (pageH + gap) + y, pageW - 2 * margin, blockH);
            if (painter) {
                painter->setFont(f);
                painter->setPen(Qt::black);
                QString prefix;
                if (b.para.bullet) prefix = QStringLiteral("• ");
                else if (b.para.numbered) prefix = QString::number(i + 1) + QStringLiteral(". ");
                int flags = Qt::TextWordWrap;
                if (b.para.align == QLatin1String("center")) flags |= Qt::AlignHCenter;
                else if (b.para.align == QLatin1String("right")) flags |= Qt::AlignRight;
                painter->drawText(cr, flags, prefix + t);
                if (i == m_selected && !m_readOnly) {
                    painter->setPen(QColor(0x25, 0x63, 0xeb));
                    painter->drawRect(cr.adjusted(-2, -2, 2, 2));
                }
            }
            QRectF widgetRect(cr.x(), cr.y(), cr.width(), cr.height());
            m_hits << widgetRect;
        } else {
            int cols = 1;
            for (const QStringList &r : b.table.rows) cols = qMax(cols, r.size());
            double rowH = 24;
            blockH = qMax(1, b.table.rows.size()) * rowH + 8;
            if (y + blockH > pageH - margin) newPage();
            QRectF tr(x + margin, gap + page * (pageH + gap) + y, pageW - 2 * margin, blockH);
            if (painter && cols > 0) {
                double cw = tr.width() / cols;
                painter->setPen(Qt::black);
                painter->drawRect(tr);
                for (int r = 0; r < b.table.rows.size(); ++r) {
                    for (int c = 0; c < b.table.rows[r].size(); ++c) {
                        QRectF cell(tr.x() + c * cw, tr.y() + r * rowH, cw, rowH);
                        painter->drawRect(cell);
                        painter->drawText(cell.adjusted(4, 2, -4, -2), Qt::AlignVCenter | Qt::TextWordWrap, b.table.rows[r][c]);
                    }
                }
                if (i == m_selected && !m_readOnly) {
                    painter->setPen(QColor(0x25, 0x63, 0xeb));
                    painter->drawRect(tr.adjusted(-2, -2, 2, 2));
                }
            }
            m_hits << tr;
        }
        y += blockH;
    }
    m_pageCount = page;
    if (painter) painter->end();
    // Resize the widget to fit all pages so a parent scroll area can scroll it.
    double neededW = 2 * x + pageW;
    double neededH = gap + page * (pageH + gap);
    if (int(neededW) != width() || int(neededH) != height()) {
        setMinimumSize(int(neededW), int(neededH));
        resize(int(neededW), int(neededH));
    }
}

void DocView::paintEvent(QPaintEvent *event)
{
    Q_UNUSED(event);
    QPainter p(this);
    layoutPages(&p);
}

void DocView::mousePressEvent(QMouseEvent *event)
{
    if (!m_model) return;
    // m_hits is only valid after layoutPages; recompute with a null painter.
    layoutPages(nullptr);
    for (int i = 0; i < m_hits.size(); ++i) {
        if (m_hits[i].contains(event->position())) { m_selected = i; setFocus(); update(); return; }
    }
}

void DocView::ensureCursorVisible()
{
    if (auto *area = qobject_cast<QScrollArea *>(parentWidget() ? parentWidget()->parentWidget() : nullptr)) {
        if (m_selected >= 0 && m_selected < m_hits.size()) area->ensureVisible(int(m_hits[m_selected].center().x()), int(m_hits[m_selected].center().y()), 40, 40);
    }
}

void DocView::keyPressEvent(QKeyEvent *event)
{
    if (!m_model || m_readOnly) { QWidget::keyPressEvent(event); return; }
    if (m_selected < 0 || m_selected >= m_model->blocks.size()) return;
    docx::Block &b = m_model->blocks[m_selected];
    if (b.kind != docx::Block::Para) { QWidget::keyPressEvent(event); return; }
    if (b.para.runs.isEmpty()) { docx::Run r; b.para.runs << r; }
    if (event->key() == Qt::Key_Backspace) {
        docx::Run &r = b.para.runs.last();
        if (!r.text.isEmpty()) r.text.chop(1);
        m_model->dirty = true; emit modified(); update();
        return;
    }
    if (event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter) {
        docx::Block nb; nb.kind = docx::Block::Para;
        docx::Paragraph p; docx::Run r; p.runs << r; nb.para = p;
        m_model->blocks.insert(m_selected + 1, nb);
        m_selected++;
        m_model->dirty = true; emit modified(); update();
        return;
    }
    if (event->key() == Qt::Key_Up && m_selected > 0) { --m_selected; update(); return; }
    if (event->key() == Qt::Key_Down && m_selected + 1 < m_model->blocks.size()) { ++m_selected; update(); return; }
    if ((event->modifiers() & Qt::ControlModifier) && event->key() == Qt::Key_B) {
        docx::Run &r = b.para.runs.last();
        r.bold = !r.bold; m_model->dirty = true; emit modified(); update(); return;
    }
    QString t = event->text();
    if (!t.isEmpty() && t.at(0).isPrint()) {
        b.para.runs.last().text += t;
        m_model->dirty = true; emit modified(); update();
    } else {
        QWidget::keyPressEvent(event);
    }
}

} // namespace flux::ui
