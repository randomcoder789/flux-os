#include "ui/modebar.h"
#include <QAction>
#include <QHBoxLayout>
#include <QMenu>
#include <QPushButton>
#include <QToolButton>
#include <QString>

namespace flux::ui {

ModeBar::ModeBar(QWidget *parent) : QWidget(parent)
{
    auto *lay = new QHBoxLayout(this);
    lay->setContentsMargins(6, 6, 6, 6);
    lay->setSpacing(6);
    auto makeButton = [this](const QString &text, QPushButton **out) {
        auto *b = new QPushButton(text, this);
        b->setMinimumHeight(42);
        b->setMinimumWidth(96);
        b->setFocusPolicy(Qt::NoFocus); // Keep keyboard focus in the editor on touch screens.
        *out = b;
        return b;
    };
    m_doc = makeButton(QStringLiteral("Document"), &m_doc);
    m_sheet = makeButton(QStringLiteral("Spreadsheet"), &m_sheet);
    m_slides = makeButton(QStringLiteral("Slides"), &m_slides);
    lay->addWidget(m_doc);
    lay->addWidget(m_sheet);
    lay->addWidget(m_slides);

    auto *newBtn = new QToolButton(this);
    newBtn->setText(QStringLiteral("New"));
    newBtn->setMinimumHeight(42);
    newBtn->setPopupMode(QToolButton::InstantPopup);
    auto *menu = new QMenu(newBtn);
    QAction *newDoc = menu->addAction(QStringLiteral("New Document"));
    QAction *newSheet = menu->addAction(QStringLiteral("New Spreadsheet"));
    QAction *newSlides = menu->addAction(QStringLiteral("New Slide Deck"));
    connect(newDoc, &QAction::triggered, this, [this] { emit newChosen(0); });
    connect(newSheet, &QAction::triggered, this, [this] { emit newChosen(1); });
    connect(newSlides, &QAction::triggered, this, [this] { emit newChosen(2); });
    newBtn->setMenu(menu);
    newBtn->setFocusPolicy(Qt::NoFocus);
    lay->addWidget(newBtn);

    auto *open = new QPushButton(QStringLiteral("Open"), this);
    open->setMinimumHeight(42); open->setFocusPolicy(Qt::NoFocus);
    auto *save = new QPushButton(QStringLiteral("Save"), this);
    save->setMinimumHeight(42); save->setFocusPolicy(Qt::NoFocus);
    auto *saveAs = new QPushButton(QStringLiteral("Save As"), this);
    saveAs->setMinimumHeight(42); saveAs->setFocusPolicy(Qt::NoFocus);
    lay->addWidget(open); lay->addWidget(save); lay->addWidget(saveAs);

    lay->addStretch(1);
    m_show = new QPushButton(QStringLiteral("Start slideshow"), this);
    m_show->setMinimumHeight(42);
    m_show->setFocusPolicy(Qt::NoFocus);
    m_show->setVisible(false);
    lay->addWidget(m_show);

    connect(m_doc, &QPushButton::clicked, this, [this] { emit modeChosen(0); });
    connect(m_sheet, &QPushButton::clicked, this, [this] { emit modeChosen(1); });
    connect(m_slides, &QPushButton::clicked, this, [this] { emit modeChosen(2); });
    connect(open, &QPushButton::clicked, this, &ModeBar::openChosen);
    connect(save, &QPushButton::clicked, this, &ModeBar::saveChosen);
    connect(saveAs, &QPushButton::clicked, this, &ModeBar::saveAsChosen);
    connect(m_show, &QPushButton::clicked, this, &ModeBar::slideshowChosen);
}

void ModeBar::setMode(int mode)
{
    const QString style = QStringLiteral("QPushButton { font-weight: bold; border: 2px solid palette(highlight); border-radius: 6px; padding: 4px 10px; }");
    m_doc->setStyleSheet(mode == 0 ? style : QString());
    m_sheet->setStyleSheet(mode == 1 ? style : QString());
    m_slides->setStyleSheet(mode == 2 ? style : QString());
    m_show->setVisible(mode == 2);
}

} // namespace flux::ui
