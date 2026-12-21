#pragma once
#include "ooxml/package.h"
#include <QList>
#include <QString>
#include <QStringList>

namespace flux::pptx {

struct Shape {
    enum Kind { Text, Rect, Ellipse, Line } kind = Text;
    // Fractions of slide width/height.
    double x = 0.1, y = 0.1, w = 0.8, h = 0.15;
    QString text;
    QString fill = QStringLiteral("ffffff");
    QString stroke = QStringLiteral("333333");
    double fontSize = 24;
    bool bold = false;
};

struct Slide {
    QList<Shape> shapes;
    QString background = QStringLiteral("ffffff");
};

struct Deck {
    QList<Slide> slides;
    QString path;
    QStringList warnings;
    QString error;
    ooxml::Package original;
    bool fromPackage = false;
    bool opened = false;
    bool readOnly = false;
    bool dirty = false;
    qint64 widthEmu = 12192000;
    qint64 heightEmu = 6858000;
};

bool readPptx(const QString &path, Deck &deck);
bool writePptx(const QString &path, Deck &deck, QString *error = nullptr);
Deck newPptx();

} // namespace flux::pptx
