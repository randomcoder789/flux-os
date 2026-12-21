#include "xlsx/model.h"
#include "ooxml/compat.h"
#include "ooxml/xml.h"
#include <algorithm>
#include <cmath>

namespace flux::xlsx {

static const char *S = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";

static xmlNodePtr schild(xmlNodePtr parent, const char *name, const QString &value = QString())
{
    return xml::addChildNS(parent, S, name, value);
}

static QByteArray contentTypes(int sheetCount)
{
    QString s = QStringLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>");
    for (int i = 1; i <= sheetCount; ++i)
        s += QStringLiteral("<Override PartName=\"/xl/worksheets/sheet%1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>").arg(i);
    s += QStringLiteral("</Types>");
    return s.toUtf8();
}

static QByteArray rootRels()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>"
        "</Relationships>");
}

static QByteArray stylesXml()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        "<fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
        "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
        "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
        "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs>"
        "</styleSheet>");
}

static QByteArray workbookXml(const QList<Sheet> &sheets)
{
    xmlDocPtr doc = xml::newDocRoot("workbook", S, nullptr);
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNsPtr rns = xmlNewNs(root, reinterpret_cast<const xmlChar *>("http://schemas.openxmlformats.org/officeDocument/2006/relationships"), reinterpret_cast<const xmlChar *>("r"));
    xmlNodePtr ss = schild(root, "sheets");
    for (int i = 0; i < sheets.size(); ++i) {
        xmlNodePtr sh = schild(ss, "sheet");
        xml::setAttr(sh, "name", sheets[i].name);
        xml::setAttr(sh, "sheetId", QString::number(i + 1));
        xmlNsPtr ns = xmlSearchNsByHref(doc, sh, reinterpret_cast<const xmlChar *>("http://schemas.openxmlformats.org/officeDocument/2006/relationships"));
        xmlSetNsProp(sh, ns ? ns : rns, reinterpret_cast<const xmlChar *>("id"), reinterpret_cast<const xmlChar *>(QStringLiteral("rId%1").arg(i + 1).toUtf8().constData()));
    }
    QByteArray out = xml::serialize(doc);
    xmlFreeDoc(doc);
    return out;
}

static QByteArray workbookRels(int sheetCount)
{
    QString s = QStringLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">");
    for (int i = 1; i <= sheetCount; ++i)
        s += QStringLiteral("<Relationship Id=\"rId%1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet%1.xml\"/>").arg(i);
    s += QStringLiteral("<Relationship Id=\"rId%1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>").arg(sheetCount + 1);
    s += QStringLiteral("</Relationships>");
    return s.toUtf8();
}

static QByteArray newWorksheet()
{
    return QByteArrayLiteral(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>");
}

static void addCell(xmlNodePtr row, const Cell &c, int r, int col, xmlDocPtr sheetDoc)
{
    if (c.unsupported && !c.rawXml.isEmpty()) {
        xmlDocPtr tmp = xml::parse(c.rawXml.toUtf8());
        if (tmp && xmlDocGetRootElement(tmp)) {
            xmlNodePtr copy = xmlDocCopyNode(xmlDocGetRootElement(tmp), sheetDoc, 1);
            if (copy) xmlAddChild(row, copy);
        }
        if (tmp) xmlFreeDoc(tmp);
        return;
    }
    xmlNodePtr cn = schild(row, "c");
    xml::setAttr(cn, "r", ooxml::cellRef(r, col));
    if (c.styleId >= 0) xml::setAttr(cn, "s", QString::number(c.styleId));
    if (!c.formula.isEmpty()) {
        schild(cn, "f", c.formula);
        if (c.kind == Cell::Text) { xml::setAttr(cn, "t", QStringLiteral("str")); schild(cn, "v", c.text); }
        else if (c.kind == Cell::Bool) { xml::setAttr(cn, "t", QStringLiteral("b")); schild(cn, "v", c.boolean ? QStringLiteral("1") : QStringLiteral("0")); }
        else if (c.kind == Cell::Error) { xml::setAttr(cn, "t", QStringLiteral("e")); schild(cn, "v", c.error); }
        else if (c.kind == Cell::Number) schild(cn, "v", QString::number(c.number, 'g', 17));
        else schild(cn, "v", QString());
        return;
    }
    if (c.kind == Cell::Empty) return;
    if (c.kind == Cell::Text) {
        xml::setAttr(cn, "t", QStringLiteral("inlineStr"));
        xmlNodePtr is = schild(cn, "is");
        xmlNodePtr t = schild(is, "t");
        xml::setXmlSpacePreserve(t);
        xmlAddChild(t, xmlNewText(reinterpret_cast<const xmlChar *>(c.text.toUtf8().constData())));
    } else if (c.kind == Cell::Bool) {
        xml::setAttr(cn, "t", QStringLiteral("b"));
        schild(cn, "v", c.boolean ? QStringLiteral("1") : QStringLiteral("0"));
    } else if (c.kind == Cell::Error) {
        xml::setAttr(cn, "t", QStringLiteral("e"));
        schild(cn, "v", c.error);
    } else if (c.kind == Cell::Number) {
        schild(cn, "v", QString::number(c.number, 'g', 17));
    }
}

static QByteArray buildWorksheet(const Sheet &sheet, const QByteArray &originalBytes)
{
    xmlDocPtr doc = nullptr;
    if (!originalBytes.isEmpty()) doc = xml::parse(originalBytes);
    if (!doc) {
        doc = xml::parse(newWorksheet());
    }
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNodePtr sheetData = xml::child(root, "sheetData");
    if (!sheetData) { sheetData = schild(root, "sheetData"); }
    xmlNodePtr ch = sheetData->children;
    while (ch) { xmlNodePtr next = ch->next; xmlUnlinkNode(ch); xmlFreeNode(ch); ch = next; }
    QMap<int, QMap<int, const Cell *>> byRow;
    for (auto it = sheet.cells.constBegin(); it != sheet.cells.constEnd(); ++it)
        byRow[it.key().first].insert(it.key().second, &it.value());
    for (auto rit = byRow.constBegin(); rit != byRow.constEnd(); ++rit) {
        xmlNodePtr row = schild(sheetData, "row");
        xml::setAttr(row, "r", QString::number(rit.key() + 1));
        for (auto cit = rit.value().constBegin(); cit != rit.value().constEnd(); ++cit)
            addCell(row, *cit.value(), rit.key(), cit.key(), doc);
    }
    // Update the dimension if present.
    if (xmlNodePtr dim = xml::child(root, "dimension")) {
        int maxR = sheet.maxRow(), maxC = sheet.maxCol();
        if (maxR >= 0 && maxC >= 0)
            xml::setAttr(dim, "ref", QStringLiteral("A1:%1").arg(ooxml::cellRef(maxR, maxC)));
    }
    QByteArray out = xml::serialize(doc);
    xmlFreeDoc(doc);
    return out;
}

bool writeXlsx(const QString &path, Workbook &wb, QString *error)
{
    QMap<QString, QByteArray> entries = wb.fromPackage ? wb.original.entries() : QMap<QString, QByteArray>();
    if (!wb.fromPackage) {
        entries.insert(QStringLiteral("[Content_Types].xml"), contentTypes(wb.sheets.size()));
        entries.insert(QStringLiteral("_rels/.rels"), rootRels());
        entries.insert(QStringLiteral("xl/workbook.xml"), workbookXml(wb.sheets));
        entries.insert(QStringLiteral("xl/_rels/workbook.xml.rels"), workbookRels(wb.sheets.size()));
        entries.insert(QStringLiteral("xl/styles.xml"), stylesXml());
        for (int i = 0; i < wb.sheets.size(); ++i) wb.sheets[i].part = QStringLiteral("xl/worksheets/sheet%1.xml").arg(i + 1);
    }
    for (int i = 0; i < wb.sheets.size(); ++i) {
        const Sheet &s = wb.sheets[i];
        QString part = s.part.isEmpty() ? QStringLiteral("xl/worksheets/sheet%1.xml").arg(i + 1) : s.part;
        QByteArray original = wb.fromPackage ? wb.original.entry(part) : QByteArray();
        entries.insert(part, buildWorksheet(s, original));
    }
    if (!ooxml::Package::writeAtomic(path, entries, error)) return false;
    wb.path = path;
    wb.dirty = false;
    Workbook fresh;
    if (readXlsx(path, fresh)) {
        wb = fresh;
    } else {
        wb.fromPackage = true;
        wb.original.read(path);
    }
    return true;
}

} // namespace flux::xlsx
