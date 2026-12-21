#include "pptx/model.h"

namespace flux::pptx {

Deck newPptx()
{
    Deck d;
    d.opened = true;
    d.dirty = true;
    Slide s;
    Shape title;
    title.kind = Shape::Text; title.x = 0.1; title.y = 0.1; title.w = 0.8; title.h = 0.2;
    title.text = QStringLiteral("Title"); title.fontSize = 36; title.bold = true;
    Shape body;
    body.kind = Shape::Text; body.x = 0.1; body.y = 0.35; body.w = 0.8; body.h = 0.5;
    body.text = QStringLiteral("Text"); body.fontSize = 24;
    s.shapes << title << body;
    d.slides << s;
    return d;
}

} // namespace flux::pptx
