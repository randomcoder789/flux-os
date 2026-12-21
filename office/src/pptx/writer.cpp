#include "pptx/model.h"
#include "ooxml/xml.h"
#include <QMap>

namespace flux::pptx {

static const char *P = "http://schemas.openxmlformats.org/presentationml/2006/main";
static const char *A = "http://schemas.openxmlformats.org/drawingml/2006/main";
static const char *R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

static xmlNodePtr pchild(xmlNodePtr parent, const char *name, const QString &value = QString())
{
    return xml::addChildNS(parent, P, name, value);
}
static xmlNodePtr achild(xmlNodePtr parent, const char *name, const QString &value = QString())
{
    return xml::addChildNS(parent, A, name, value);
}

static QByteArray slideXml(const Slide &slide, qint64 wEmu, qint64 hEmu, int index)
{
    xmlDocPtr doc = xml::newDocRoot("sld", P, "p");
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNewNs(root, reinterpret_cast<const xmlChar *>(A), reinterpret_cast<const xmlChar *>("a"));
    xmlNewNs(root, reinterpret_cast<const xmlChar *>(R), reinterpret_cast<const xmlChar *>("r"));
    xmlNodePtr cSld = pchild(root, "cSld");
    xmlNodePtr bg = pchild(cSld, "bg");
    xmlNodePtr bgPr = pchild(bg, "bgPr");
    xmlNodePtr bgFill = achild(bgPr, "solidFill");
    xml::setAttr(achild(bgFill, "srgbClr"), "val", slide.background);
    xmlNodePtr tree = pchild(cSld, "spTree");
    xmlNodePtr nv = pchild(tree, "nvGrpSpPr");
    xmlNodePtr grpNv = pchild(nv, "cNvPr");
    xml::setAttr(grpNv, "id", QStringLiteral("1"));
    xml::setAttr(grpNv, "name", QString());
    pchild(nv, "cNvGrpSpPr");
    pchild(nv, "nvPr");
    xmlNodePtr grpSpPr = pchild(tree, "grpSpPr");
    xmlNodePtr grpXfrm = achild(grpSpPr, "xfrm");
    xmlNodePtr off0 = achild(grpXfrm, "off"); xml::setAttr(off0, "x", QStringLiteral("0")); xml::setAttr(off0, "y", QStringLiteral("0"));
    xmlNodePtr ext0 = achild(grpXfrm, "ext"); xml::setAttr(ext0, "cx", QStringLiteral("0")); xml::setAttr(ext0, "cy", QStringLiteral("0"));
    xmlNodePtr chOff = achild(grpXfrm, "chOff"); xml::setAttr(chOff, "x", QStringLiteral("0")); xml::setAttr(chOff, "y", QStringLiteral("0"));
    xmlNodePtr chExt = achild(grpXfrm, "chExt"); xml::setAttr(chExt, "cx", QString::number(wEmu)); xml::setAttr(chExt, "cy", QString::number(hEmu));
    int id = 2;
    for (const Shape &shape : slide.shapes) {
        xmlNodePtr sp = pchild(tree, "sp");
        xmlNodePtr nvSp = pchild(sp, "nvSpPr");
        xmlNodePtr cNvPr = pchild(nvSp, "cNvPr");
        xml::setAttr(cNvPr, "id", QString::number(id++));
        xml::setAttr(cNvPr, "name", QStringLiteral("Shape %1").arg(id));
        pchild(nvSp, "cNvSpPr");
        pchild(nvSp, "nvPr");
        xmlNodePtr spPr = pchild(sp, "spPr");
        xmlNodePtr xfrm = achild(spPr, "xfrm");
        xmlNodePtr off = achild(xfrm, "off");
        xml::setAttr(off, "x", QString::number(qRound64(shape.x * wEmu)));
        xml::setAttr(off, "y", QString::number(qRound64(shape.y * hEmu)));
        xmlNodePtr ext = achild(xfrm, "ext");
        xml::setAttr(ext, "cx", QString::number(qRound64(shape.w * wEmu)));
        xml::setAttr(ext, "cy", QString::number(qRound64(shape.h * hEmu)));
        xmlNodePtr geom = achild(spPr, "prstGeom");
        const char *prst = shape.kind == Shape::Ellipse ? "ellipse" : shape.kind == Shape::Line ? "line" : "rect";
        xml::setAttr(geom, "prst", QString::fromLatin1(prst));
        achild(geom, "avLst");
        if (shape.kind != Shape::Line) {
            xmlNodePtr fill = achild(spPr, "solidFill");
            xml::setAttr(achild(fill, "srgbClr"), "val", shape.fill);
        }
        xmlNodePtr ln = achild(spPr, "ln");
        xml::setAttr(ln, "w", QStringLiteral("12700"));
        xmlNodePtr lnFill = achild(ln, "solidFill");
        xml::setAttr(achild(lnFill, "srgbClr"), "val", shape.stroke);
        if (shape.kind == Shape::Text) {
            xmlNodePtr tx = pchild(sp, "txBody");
            achild(tx, "bodyPr");
            achild(tx, "lstStyle");
            QStringList paragraphs = shape.text.split(QLatin1Char('\n'));
            for (const QString &line : paragraphs) {
                xmlNodePtr p = achild(tx, "p");
                xmlNodePtr r = achild(p, "r");
                xmlNodePtr rPr = achild(r, "rPr");
                xml::setAttr(rPr, "lang", QStringLiteral("en-US"));
                xml::setAttr(rPr, "sz", QString::number(qRound(shape.fontSize * 100)));
                xml::setAttr(rPr, "dirty", QStringLiteral("0"));
                if (shape.bold) xml::setAttr(rPr, "b", QStringLiteral("1"));
                xmlNodePtr fill = achild(rPr, "solidFill");
                xml::setAttr(achild(fill, "srgbClr"), "val", QStringLiteral("000000"));
                xmlNodePtr t = achild(r, "t");
                xml::setXmlSpacePreserve(t);
                xmlAddChild(t, xmlNewText(reinterpret_cast<const xmlChar *>(line.toUtf8().constData())));
            }
        }
    }
    xmlNodePtr clr = pchild(root, "clrMapOvr");
    achild(clr, "masterClrMapping");
    Q_UNUSED(index);
    QByteArray out = xml::serialize(doc);
    xmlFreeDoc(doc);
    return out;
}

static const char *kContentTypesHead =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>"
    "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>"
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>"
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>";

static QByteArray contentTypes(int slides)
{
    QString s = QString::fromLatin1(kContentTypesHead);
    for (int i = 1; i <= slides; ++i)
        s += QStringLiteral("<Override PartName=\"/ppt/slides/slide%1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>").arg(i);
    s += QStringLiteral("</Types>");
    return s.toUtf8();
}

static QByteArray presentationXml(const Deck &deck)
{
    xmlDocPtr doc = xml::newDocRoot("presentation", P, "p");
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNsPtr rns = xmlNewNs(root, reinterpret_cast<const xmlChar *>(R), reinterpret_cast<const xmlChar *>("r"));
    xmlNodePtr masters = pchild(root, "sldMasterIdLst");
    xml::setAttr(pchild(masters, "sldMasterId"), "id", QStringLiteral("2147483648"));
    xmlNodePtr lst = pchild(root, "sldIdLst");
    for (int i = 0; i < deck.slides.size(); ++i) {
        xmlNodePtr sid = pchild(lst, "sldId");
        xml::setAttr(sid, "id", QString::number(256 + i));
        xmlSetNsProp(sid, rns, reinterpret_cast<const xmlChar *>("id"),
                     reinterpret_cast<const xmlChar *>(QStringLiteral("rId%1").arg(i + 1).toUtf8().constData()));
    }
    xmlNodePtr sz = pchild(root, "sldSz");
    xml::setAttr(sz, "cx", QString::number(deck.widthEmu));
    xml::setAttr(sz, "cy", QString::number(deck.heightEmu));
    xmlNodePtr notes = pchild(root, "notesSz");
    xml::setAttr(notes, "cx", QStringLiteral("6858000"));
    xml::setAttr(notes, "cy", QStringLiteral("9144000"));
    pchild(root, "defaultTextStyle");
    QByteArray out = xml::serialize(doc);
    xmlFreeDoc(doc);
    return out;
}

static QByteArray presentationRels(int slides)
{
    QString s = QStringLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rIdMaster\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>");
    for (int i = 1; i <= slides; ++i)
        s += QStringLiteral("<Relationship Id=\"rId%1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide%1.xml\"/>").arg(i);
    s += QStringLiteral("</Relationships>");
    return s.toUtf8();
}

static QByteArray rootRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>"
        "</Relationships>");
}

static QByteArray slideMasterXml()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<p:sldMaster xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\">"
        "<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>"
        "<p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
        "</p:spTree></p:cSld>"
        "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"
        "<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rIdLayout\"/></p:sldLayoutIdLst>"
        "<p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles>"
        "</p:sldMaster>");
}

static QByteArray slideMasterRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rIdLayout\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>"
        "<Relationship Id=\"rIdTheme\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"../theme/theme1.xml\"/>"
        "</Relationships>");
}

static QByteArray slideLayoutXml()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<p:sldLayout xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" type=\"blank\" preserve=\"1\">"
        "<p:cSld name=\"Blank\"><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>"
        "<p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
        "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>");
}

static QByteArray slideLayoutRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rIdMaster\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster1.xml\"/>"
        "</Relationships>");
}

static QByteArray themeXml()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"Flux\"><a:themeElements>"
        "<a:clrScheme name=\"Flux\"><a:dk1><a:srgbClr val=\"000000\"/></a:dk1><a:lt1><a:srgbClr val=\"FFFFFF\"/></a:lt1>"
        "<a:dk2><a:srgbClr val=\"1F2937\"/></a:dk2><a:lt2><a:srgbClr val=\"F3F4F6\"/></a:lt2>"
        "<a:accent1><a:srgbClr val=\"2563EB\"/></a:accent1><a:accent2><a:srgbClr val=\"DC2626\"/></a:accent2>"
        "<a:accent3><a:srgbClr val=\"16A34A\"/></a:accent3><a:accent4><a:srgbClr val=\"D97706\"/></a:accent4>"
        "<a:accent5><a:srgbClr val=\"7C3AED\"/></a:accent5><a:accent6><a:srgbClr val=\"0891B2\"/></a:accent6>"
        "<a:hlink><a:srgbClr val=\"0563C1\"/></a:hlink><a:folHlink><a:srgbClr val=\"954F72\"/></a:folHlink></a:clrScheme>"
        "<a:fontScheme name=\"Flux\"><a:majorFont><a:latin typeface=\"DejaVu Sans\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:majorFont>"
        "<a:minorFont><a:latin typeface=\"DejaVu Sans\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme>"
        "<a:fmtScheme name=\"Flux\"><a:fillStyleLst><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill></a:fillStyleLst>"
        "<a:lnStyleLst><a:ln w=\"9525\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln></a:lnStyleLst>"
        "<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>"
        "<a:bgFillStyleLst><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme>"
        "</a:themeElements></a:theme>");
}

static QByteArray slideRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>"
        "</Relationships>");
}

bool writePptx(const QString &path, Deck &deck, QString *error)
{
    QMap<QString, QByteArray> entries = deck.fromPackage ? deck.original.entries() : QMap<QString, QByteArray>();
    if (!deck.fromPackage) {
        entries.insert(QStringLiteral("[Content_Types].xml"), contentTypes(deck.slides.size()));
        entries.insert(QStringLiteral("_rels/.rels"), rootRels());
        entries.insert(QStringLiteral("ppt/presentation.xml"), presentationXml(deck));
        entries.insert(QStringLiteral("ppt/_rels/presentation.xml.rels"), presentationRels(deck.slides.size()));
        entries.insert(QStringLiteral("ppt/slideMasters/slideMaster1.xml"), slideMasterXml());
        entries.insert(QStringLiteral("ppt/slideMasters/_rels/slideMaster1.xml.rels"), slideMasterRels());
        entries.insert(QStringLiteral("ppt/slideLayouts/slideLayout1.xml"), slideLayoutXml());
        entries.insert(QStringLiteral("ppt/slideLayouts/_rels/slideLayout1.xml.rels"), slideLayoutRels());
        entries.insert(QStringLiteral("ppt/theme/theme1.xml"), themeXml());
    }
    for (int i = 0; i < deck.slides.size(); ++i) {
        QString part = QStringLiteral("ppt/slides/slide%1.xml").arg(i + 1);
        entries.insert(part, slideXml(deck.slides[i], deck.widthEmu, deck.heightEmu, i + 1));
        if (!deck.fromPackage) entries.insert(QStringLiteral("ppt/slides/_rels/slide%1.xml.rels").arg(i + 1), slideRels());
    }
    if (!ooxml::Package::writeAtomic(path, entries, error)) return false;
    deck.path = path;
    deck.dirty = false;
    Deck fresh;
    if (readPptx(path, fresh)) {
        deck = fresh;
    } else {
        deck.fromPackage = true;
        deck.original.read(path);
    }
    return true;
}

} // namespace flux::pptx
