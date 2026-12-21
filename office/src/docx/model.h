#pragma once
#include "ooxml/package.h"
#include <QList>
#include <QString>
#include <QStringList>

namespace flux::docx {

struct Run {
    QString text;
    bool bold = false;
    bool italic = false;
    bool underline = false;
    int sizeHalfPts = 22;
    QString color;
};

struct Paragraph {
    QList<Run> runs;
    QString style;
    QString align;
    bool bullet = false;
    bool numbered = false;
    int level = 0;
};

struct Table {
    QList<QStringList> rows;
};

struct Block {
    enum Kind { Para, TableBlock } kind = Para;
    Paragraph para;
    Table table;
};

struct DocModel {
    QList<Block> blocks;
    QString path;
    QString title;
    ooxml::Package original;
    bool fromPackage = false;
    bool opened = false;
    bool readOnly = false;
    bool dirty = false;
    QStringList warnings;
    QString error;

    bool hasOnlyParagraphs() const;
};

bool readDocx(const QString &path, DocModel &model);
bool writeDocx(const QString &path, DocModel &model, QString *error = nullptr);
DocModel newDocx();

} // namespace flux::docx
