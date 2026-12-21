#include "docx/model.h"

namespace flux::docx {

bool DocModel::hasOnlyParagraphs() const
{
    for (const auto &b : blocks) if (b.kind != Block::Para) return false;
    return true;
}

DocModel newDocx()
{
    DocModel m;
    m.opened = true;
    Block b; b.kind = Block::Para;
    Paragraph p; Run r; r.text = QString();
    p.runs << r; b.para = p;
    m.blocks << b;
    m.dirty = true;
    return m;
}

} // namespace flux::docx
