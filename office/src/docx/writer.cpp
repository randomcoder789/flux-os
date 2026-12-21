#include "docx/model.h"
#include "ooxml/xml.h"
#include <QMap>

namespace flux::docx {

static const char *W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";

static xmlNodePtr wchild(xmlNodePtr parent, const char *name, const QString &value = QString())
{
    return xml::addChildNS(parent, W, name, value);
}

static QByteArray contentTypes()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>"
        "</Types>");
}

static QByteArray rootRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>"
        "</Relationships>");
}

static void addRun(xmlDocPtr doc, xmlNodePtr p, const Run &r)
{
    Q_UNUSED(doc);
    xmlNodePtr rn = wchild(p, "r");
    xmlNodePtr rPr = wchild(rn, "rPr");
    if (r.bold) xml::setAttr(wchild(rPr, "b"), "val", QStringLiteral("1"));
    if (r.italic) xml::setAttr(wchild(rPr, "i"), "val", QStringLiteral("1"));
    if (r.underline) xml::setAttr(wchild(rPr, "u"), "val", QStringLiteral("single"));
    if (r.sizeHalfPts > 0) xml::setAttr(wchild(rPr, "sz"), "val", QString::number(r.sizeHalfPts));
    if (!r.color.isEmpty()) xml::setAttr(wchild(rPr, "color"), "val", r.color);
    QStringList parts = r.text.split(QLatin1Char('\n'));
    for (int i = 0; i < parts.size(); ++i) {
        if (i > 0) wchild(rn, "br");
        if (!parts[i].isEmpty()) {
            xmlNodePtr t = wchild(rn, "t");
            xml::setXmlSpacePreserve(t);
            xmlAddChild(t, xmlNewText(reinterpret_cast<const xmlChar *>(parts[i].toUtf8().constData())));
        }
    }
}

static QByteArray buildDocument(const DocModel &m)
{
    xmlDocPtr doc = xml::newDocRoot("document", W, nullptr);
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNodePtr body = wchild(root, "body");
    for (const Block &b : m.blocks) {
        if (b.kind == Block::TableBlock) {
            xmlNodePtr tbl = wchild(body, "tbl");
            xmlNodePtr pr = wchild(tbl, "tblPr");
            xmlNodePtr borders = wchild(pr, "tblBorders");
            for (const char *side : {"top", "left", "bottom", "right", "insideH", "insideV"}) {
                xmlNodePtr e = wchild(borders, side);
                xml::setAttr(e, "val", QStringLiteral("single"));
                xml::setAttr(e, "sz", QStringLiteral("4"));
                xml::setAttr(e, "space", QStringLiteral("0"));
                xml::setAttr(e, "color", QStringLiteral("auto"));
            }
            for (const QStringList &row : b.table.rows) {
                xmlNodePtr tr = wchild(tbl, "tr");
                for (const QString &cell : row) {
                    xmlNodePtr tc = wchild(tr, "tc");
                    for (const QString &line : cell.split(QLatin1Char('\n'))) {
                        xmlNodePtr p = wchild(tc, "p");
                        Run r; r.text = line;
                        addRun(doc, p, r);
                    }
                }
            }
            continue;
        }
        const Paragraph &para = b.para;
        xmlNodePtr p = wchild(body, "p");
        xmlNodePtr pPr = wchild(p, "pPr");
        if (!para.style.isEmpty()) xml::setAttr(wchild(pPr, "pStyle"), "val", para.style);
        if (!para.align.isEmpty()) xml::setAttr(wchild(pPr, "jc"), "val", para.align);
        if (para.bullet || para.numbered) {
            // Only use list numbering when the original package already has numbering.xml.
            xmlNodePtr numPr = wchild(pPr, "numPr");
            xml::setAttr(wchild(numPr, "ilvl"), "val", QString::number(para.level));
            xml::setAttr(wchild(numPr, "numId"), "val", para.numbered ? QStringLiteral("2") : QStringLiteral("1"));
        }
        if (para.runs.isEmpty()) {
            Run r; addRun(doc, p, r);
        } else {
            for (const Run &r : para.runs) addRun(doc, p, r);
        }
    }
    xmlNodePtr sect = wchild(body, "sectPr");
    xmlNodePtr pgSz = wchild(sect, "pgSz");
    xml::setAttr(pgSz, "w", QStringLiteral("11906"));
    xml::setAttr(pgSz, "h", QStringLiteral("16838"));
    xmlNodePtr pgMar = wchild(sect, "pgMar");
    for (const char *k : {"top", "right", "bottom", "left"}) xml::setAttr(pgMar, k, QStringLiteral("1440"));
    QByteArray out = xml::serialize(doc);
    xmlFreeDoc(doc);
    return out;
}

bool writeDocx(const QString &path, DocModel &model, QString *error)
{
    QMap<QString, QByteArray> entries = model.fromPackage ? model.original.entries() : QMap<QString, QByteArray>();
    if (!model.fromPackage) {
        entries.insert(QStringLiteral("[Content_Types].xml"), contentTypes());
        entries.insert(QStringLiteral("_rels/.rels"), rootRels());
    }
    entries.insert(QStringLiteral("word/document.xml"), buildDocument(model));
    if (!ooxml::Package::writeAtomic(path, entries, error)) return false;
    model.path = path;
    model.fromPackage = true;
    model.dirty = false;
    model.original = ooxml::Package();
    // Reload so the next save starts from the file we just wrote.
    DocModel fresh;
    if (readDocx(path, fresh)) {
        model.original = fresh.original;
        model.readOnly = fresh.readOnly;
        model.warnings = fresh.warnings;
    }
    return true;
}

} // namespace flux::docx
