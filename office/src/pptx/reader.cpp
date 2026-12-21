#include "pptx/model.h"
#include "ooxml/xml.h"
#include <QMap>

namespace flux::pptx {

static const char *R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

static void warn(Deck &d, const QString &s)
{
    d.readOnly = true;
    if (!d.warnings.contains(s)) d.warnings << s;
}

static QString colorOf(xmlNodePtr fill)
{
    if (!fill) return QString();
    if (xmlNodePtr solid = xml::child(fill, "solidFill")) {
        if (xmlNodePtr srgb = xml::child(solid, "srgbClr")) return xml::attr(srgb, "val");
    }
    return QString();
}

static bool parseShape(Deck &deck, xmlNodePtr sp, Shape &shape)
{
    shape = Shape();
    shape.x = 0.1; shape.y = 0.1; shape.w = 0.5; shape.h = 0.1;
    xmlNodePtr spPr = xml::child(sp, "spPr");
    if (spPr) {
        for (const QString &name : xml::nodeNames(spPr)) {
            if (name != QLatin1String("xfrm") && name != QLatin1String("prstGeom") && name != QLatin1String("custGeom")
                && name != QLatin1String("solidFill") && name != QLatin1String("noFill")
                && name != QLatin1String("ln") && name != QLatin1String("effectLst"))
                warn(deck, QStringLiteral("Unsupported shape formatting (%1)").arg(name));
        }
        if (xml::child(spPr, "custGeom")) warn(deck, QStringLiteral("Freeform shape geometry"));
        if (xmlNodePtr xfrm = xml::child(spPr, "xfrm")) {
            if (xmlNodePtr off = xml::child(xfrm, "off")) {
                shape.x = xml::attr(off, "x").toDouble() / deck.widthEmu;
                shape.y = xml::attr(off, "y").toDouble() / deck.heightEmu;
            }
            if (xmlNodePtr ext = xml::child(xfrm, "ext")) {
                shape.w = xml::attr(ext, "cx").toDouble() / deck.widthEmu;
                shape.h = xml::attr(ext, "cy").toDouble() / deck.heightEmu;
            }
            if (xml::attr(xfrm, "rot") != QString() && xml::attr(xfrm, "rot") != QLatin1String("0"))
                warn(deck, QStringLiteral("Rotated shapes"));
        }
        QString prst;
        if (xmlNodePtr geom = xml::child(spPr, "prstGeom")) prst = xml::attr(geom, "prst");
        if (prst == QLatin1String("ellipse") || prst == QLatin1String("circle")) shape.kind = Shape::Ellipse;
        else if (prst == QLatin1String("line")) shape.kind = Shape::Line;
        else if (prst == QLatin1String("rect") || prst.isEmpty()) shape.kind = xml::child(sp, "txBody") ? Shape::Text : Shape::Rect;
        else warn(deck, QStringLiteral("Unsupported shape type (%1)").arg(prst));
        QString fill = colorOf(spPr);
        if (!fill.isEmpty()) shape.fill = fill;
        if (xmlNodePtr ln = xml::child(spPr, "ln")) {
            QString stroke = colorOf(ln);
            if (!stroke.isEmpty()) shape.stroke = stroke;
        }
    }
    if (xml::hasAnyChildOtherThan(sp, {QStringLiteral("nvSpPr"), QStringLiteral("spPr"), QStringLiteral("style"), QStringLiteral("txBody")})) {
        warn(deck, QStringLiteral("Unsupported shape content"));
    }
    xmlNodePtr tx = xml::child(sp, "txBody");
    if (tx) {
        QStringList paragraphs;
        for (xmlNodePtr p : xml::children(tx, "p")) {
            if (xml::hasAnyChildOtherThan(p, {QStringLiteral("r"), QStringLiteral("pPr"), QStringLiteral("endParaRPr")})) {
                warn(deck, QStringLiteral("Unsupported slide text layout"));
            }
            QString line;
            for (xmlNodePtr r : xml::children(p, "r")) {
                if (xmlNodePtr rPr = xml::child(r, "rPr")) {
                    bool ok = false; int sz = xml::attr(rPr, "sz").toInt(&ok);
                    if (ok && sz > 0) shape.fontSize = sz / 100.0;
                    shape.bold = xml::attr(rPr, "b") == QLatin1String("1");
                }
                for (xmlNodePtr t : xml::children(r, "t")) line += xml::text(t);
                if (xml::child(r, "br")) line += QLatin1Char('\n');
            }
            paragraphs << line;
        }
        shape.text = paragraphs.join(QLatin1Char('\n'));
    }
    if (xml::child(sp, "style")) {
        // Theme styling is not resolved. Keep the explicit values and warn.
        warn(deck, QStringLiteral("Theme-based shape styling"));
    }
    return true;
}

bool readPptx(const QString &path, Deck &deck)
{
    deck = Deck();
    deck.path = path;
    QString err;
    if (ooxml::Package::isEncryptedOoxml(path)) { deck.error = QStringLiteral("This file is password-protected. Flux Office cannot open it."); return false; }
    if (!deck.original.read(path, &err)) { deck.error = QStringLiteral("Cannot open the file: ") + err; return false; }
    if (ooxml::Package::isMacroEnabled(deck.original)) { deck.error = QStringLiteral("Macro-enabled files are refused. Flux Office never runs macros."); return false; }
    QString contentType;
    QString main = ooxml::Package::mainPart(deck.original, &err, &contentType);
    if (main.isEmpty()) { deck.error = err; return false; }
    if (!contentType.contains(QLatin1String("presentationml.presentation.main+xml"))) {
        deck.error = QStringLiteral("This is not a standard .pptx presentation."); return false;
    }
    QByteArray pbytes = deck.original.entry(main);
    xmlDocPtr pdoc = xml::parse(pbytes, &err);
    if (!pdoc) { deck.error = err; return false; }
    xmlNodePtr root = xmlDocGetRootElement(pdoc);
    if (xmlNodePtr sz = xml::child(root, "sldSz")) {
        qint64 cx = xml::attr(sz, "cx").toLongLong(), cy = xml::attr(sz, "cy").toLongLong();
        if (cx > 0 && cy > 0) { deck.widthEmu = cx; deck.heightEmu = cy; }
    }
    QMap<QString, QString> rels = ooxml::Package::relationships(deck.original, main, &err);
    xmlNodePtr lst = xml::child(root, "sldIdLst");
    if (!lst) { xmlFreeDoc(pdoc); deck.error = QStringLiteral("The presentation has no slides."); return false; }
    for (xmlNodePtr sid : xml::children(lst, "sldId")) {
        QString rid = xml::attrNS(sid, R, "id");
        if (rid.isEmpty()) rid = xml::attrLocal(sid, "id");
        QString part = rels.value(rid);
        if (part.isEmpty() || !deck.original.has(part)) { warn(deck, QStringLiteral("A slide part is missing")); continue; }
        xmlDocPtr sdoc = xml::parse(deck.original.entry(part), &err);
        if (!sdoc) { warn(deck, QStringLiteral("A slide could not be read")); continue; }
        xmlNodePtr sroot = xmlDocGetRootElement(sdoc);
        for (const QString &n : xml::nodeNames(sroot)) {
            if (n != QLatin1String("cSld") && n != QLatin1String("clrMapOvr")) {
                warn(deck, QStringLiteral("Unsupported slide content (%1): animations, transitions, timing or media").arg(n));
            }
        }
        Slide slide;
        xmlNodePtr cSld = xml::child(sroot, "cSld");
        if (cSld) {
            if (xmlNodePtr bg = xml::child(cSld, "bg")) {
                QString bgc = colorOf(bg);
                if (!bgc.isEmpty()) slide.background = bgc;
            }
            xmlNodePtr spTree = xml::child(cSld, "spTree");
            for (xmlNodePtr n : xml::children(spTree, "sp")) {
                Shape shape;
                parseShape(deck, n, shape);
                slide.shapes << shape;
            }
            for (xmlNodePtr n : xml::children(spTree, "pic")) {
                warn(deck, QStringLiteral("Pictures and media in slides"));
            }
            for (xmlNodePtr n : xml::children(spTree, "graphicFrame")) {
                warn(deck, QStringLiteral("Tables, charts or SmartArt in slides"));
            }
            for (xmlNodePtr n : xml::children(spTree, "grpSp")) {
                warn(deck, QStringLiteral("Grouped shapes in slides"));
            }
            for (xmlNodePtr n : xml::children(spTree, "cxnSp")) {
                warn(deck, QStringLiteral("Connector shapes in slides"));
            }
            for (xmlNodePtr n : xml::children(spTree, "AlternateContent")) {
                warn(deck, QStringLiteral("Alternate slide content"));
            }
        }
        xmlFreeDoc(sdoc);
        deck.slides << slide;
    }
    xmlFreeDoc(pdoc);
    if (deck.slides.isEmpty()) {
        deck.error = QStringLiteral("The presentation has no readable slides.");
        return false;
    }
    deck.fromPackage = true;
    deck.opened = true;
    return true;
}

} // namespace flux::pptx
