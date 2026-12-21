#pragma once
#include "docx/model.h"
#include <QRectF>
#include <QVector>
#include <QWidget>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPaintEvent>
#include <QPainter>
#include <QResizeEvent>

class QPainter;

namespace flux::ui {

class DocView : public QWidget {
    Q_OBJECT
public:
    explicit DocView(QWidget *parent = nullptr);
    void setModel(flux::docx::DocModel *model);
    void setReadOnly(bool readOnly);
    void reload();
signals:
    void modified();
protected:
    void paintEvent(QPaintEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    void keyPressEvent(QKeyEvent *event) override;
    void resizeEvent(QResizeEvent *event) override;
private:
    flux::docx::DocModel *m_model = nullptr;
    bool m_readOnly = false;
    int m_selected = 0;
    QVector<QRectF> m_hits; // widget rectangles of paragraphs and tables
    int m_pageCount = 0;
    void layoutPages(QPainter *painter);
    void ensureCursorVisible();
};

} // namespace flux::ui
