#include "xlsx/model.h"
#include "ooxml/compat.h"
#include "ooxml/xml.h"

namespace flux::xlsx {

static void warn(Workbook &wb, const QString &s)
{
    wb.readOnly = true;
    if (!wb.warnings.contains(s)) wb.warnings << s;
}

static QStringList readSharedStrings(const ooxml::Package &pkg)
{
    QStringList out;
    QByteArray bytes = pkg.entry(QStringLiteral("xl/sharedStrings.xml"));
    if (bytes.isEmpty()) return out;
    xmlDocPtr doc = xml::parse(bytes);
    if (!doc) return out;
    if (xmlNodePtr root = xmlDocGetRootElement(doc)) {
        for (xmlNodePtr si : xml::children(root, "si")) {
            QString s;
            for (xmlNodePtr t : xml::children(si, "t")) s += xml::text(t);
            for (xmlNodePtr r : xml::children(si, "r")) {
                if (xmlNodePtr t = xml::child(r, "t")) s += xml::text(t);
            }
            out << s;
        }
    }
    xmlFreeDoc(doc);
    return out;
}

static void parseCell(Workbook &wb, Sheet &sheet, xmlNodePtr node, int rowIdx, const QStringList &shared, xmlDocPtr originalDoc)
{
    QString ref = xml::attr(node, "r");
    int row = rowIdx, col = 0;
    if (!ref.isEmpty()) {
        if (!ooxml::parseCellRef(ref, &row, &col)) { warn(wb, QStringLiteral("Cell reference could not be read")); return; }
    }
    Cell cell;
    QString style = xml::attr(node, "s");
    if (!style.isEmpty()) { bool ok = false; cell.styleId = style.toInt(&ok); if (!ok) cell.styleId = -1; }
    QString type = xml::attr(node, "t");
    QStringList allowed = {QStringLiteral("f"), QStringLiteral("v"), QStringLiteral("is")};
    bool bad = xml::hasAnyChildOtherThan(node, allowed);
    xmlNodePtr f = xml::child(node, "f");
    if (f && !xml::attr(f, "t").isEmpty()) bad = true; // array/shared/dataTable formulas
    if (f && !xml::attr(f, "ref").isEmpty()) bad = true;
    if (f && !xml::attr(f, "si").isEmpty()) bad = true;
    if (bad) {
        xmlBufferPtr buf = xmlBufferCreate();
        xmlNodeDump(buf, originalDoc, node, 0, 0);
        cell.rawXml = QString::fromUtf8(reinterpret_cast<const char *>(xmlBufferContent(buf)));
        xmlBufferFree(buf);
        cell.unsupported = true;
        cell.formula = f ? xml::text(f) : QString();
        cell.stale = true;
        warn(wb, QStringLiteral("Unsupported cell feature (array/shared formula, external link or extra cell content)"));
        sheet.cells.insert(qMakePair(row, col), cell);
        return;
    }
    xmlNodePtr v = xml::child(node, "v");
    xmlNodePtr is = xml::child(node, "is");
    if (f) cell.formula = xml::text(f);
    if (type == QLatin1String("s")) {
        bool ok = false; int idx = v ? xml::text(v).toInt(&ok) : -1;
        if (ok && idx >= 0 && idx < shared.size()) cell.kind = Cell::Text, cell.text = shared[idx];
        else if (f) cell.kind = Cell::Text;
    } else if (type == QLatin1String("inlineStr")) {
        QString s;
        if (is) { for (xmlNodePtr t : xml::children(is, "t")) s += xml::text(t); for (xmlNodePtr r : xml::children(is, "r")) if (xmlNodePtr t = xml::child(r, "t")) s += xml::text(t); }
        cell.kind = Cell::Text; cell.text = s;
    } else if (type == QLatin1String("str")) {
        cell.kind = Cell::Text; cell.text = v ? xml::text(v) : QString();
    } else if (type == QLatin1String("b")) {
        cell.kind = Cell::Bool; cell.boolean = v && (xml::text(v) == QLatin1String("1") || xml::text(v).compare(QLatin1String("true"), Qt::CaseInsensitive) == 0);
    } else if (type == QLatin1String("e")) {
        cell.kind = Cell::Error; cell.error = v ? xml::text(v) : QStringLiteral("#VALUE!");
    } else if (v) {
        bool ok = false; double d = xml::text(v).toDouble(&ok);
        if (ok) { cell.kind = Cell::Number; cell.number = d; }
        else { cell.kind = Cell::Text; cell.text = xml::text(v); }
    } else if (f) {
        cell.kind = Cell::Empty;
    }
    if (!f && cell.kind == Cell::Empty && cell.styleId < 0) return;
    sheet.cells.insert(qMakePair(row, col), cell);
}

bool readXlsx(const QString &path, Workbook &wb)
{
    wb = Workbook();
    wb.path = path;
    QString err;
    if (ooxml::Package::isEncryptedOoxml(path)) { wb.error = QStringLiteral("This file is password-protected. Flux Office cannot open it."); return false; }
    if (!wb.original.read(path, &err)) { wb.error = QStringLiteral("Cannot open the file: ") + err; return false; }
    if (ooxml::Package::isMacroEnabled(wb.original)) { wb.error = QStringLiteral("Macro-enabled files are refused. Flux Office never runs macros."); return false; }
    QString contentType;
    QString main = ooxml::Package::mainPart(wb.original, &err, &contentType);
    if (main.isEmpty()) { wb.error = err; return false; }
    if (!contentType.contains(QLatin1String("spreadsheetml.sheet.main+xml"))) {
        wb.error = QStringLiteral("This is not a standard .xlsx workbook."); return false;
    }
    QByteArray wbBytes = wb.original.entry(main);
    xmlDocPtr wbDoc = xml::parse(wbBytes, &err);
    if (!wbDoc) { wb.error = err; return false; }
    xmlNodePtr root = xmlDocGetRootElement(wbDoc);
    if (!root || QString::fromUtf8(reinterpret_cast<const char *>(root->name)) != QLatin1String("workbook")) {
        xmlFreeDoc(wbDoc); wb.error = QStringLiteral("The workbook part is invalid."); return false;
    }
    QMap<QString, QString> rels = ooxml::Package::relationships(wb.original, main, &err);
    QStringList shared = readSharedStrings(wb.original);
    xmlNodePtr sheetsNode = xml::child(root, "sheets");
    if (!sheetsNode) { xmlFreeDoc(wbDoc); wb.error = QStringLiteral("The workbook has no sheets."); return false; }
    for (xmlNodePtr sn : xml::children(sheetsNode, "sheet")) {
        Sheet sheet;
        sheet.name = xml::attr(sn, "name");
        QString rid = xml::attrNS(sn, "http://schemas.openxmlformats.org/officeDocument/2006/relationships", "id");
        if (rid.isEmpty()) rid = xml::attrLocal(sn, "id");
        sheet.part = rels.value(rid);
        if (sheet.part.isEmpty() || !wb.original.has(sheet.part)) {
            warn(wb, QStringLiteral("A worksheet part is missing"));
            continue;
        }
        QByteArray sheetBytes = wb.original.entry(sheet.part);
        xmlDocPtr sdoc = xml::parse(sheetBytes, &err);
        if (!sdoc) { xmlFreeDoc(wbDoc); wb.error = QStringLiteral("A worksheet is invalid XML."); return false; }
        xmlNodePtr sroot = xmlDocGetRootElement(sdoc);
        xmlNodePtr sheetData = xml::child(sroot, "sheetData");
        if (!sheetData) { xmlFreeDoc(sdoc); xmlFreeDoc(wbDoc); wb.error = QStringLiteral("A worksheet has no data."); return false; }
        QStringList allowedSheet = {QStringLiteral("sheetPr"), QStringLiteral("dimension"), QStringLiteral("sheetViews"),
            QStringLiteral("sheetFormatPr"), QStringLiteral("cols"), QStringLiteral("sheetData"), QStringLiteral("sheetCalcPr"),
            QStringLiteral("sheetProtection"), QStringLiteral("protectedRanges"), QStringLiteral("scenarios"),
            QStringLiteral("autoFilter"), QStringLiteral("sortState"), QStringLiteral("dataConsolidate"),
            QStringLiteral("customSheetViews"), QStringLiteral("mergeCells"), QStringLiteral("phoneticPr"),
            QStringLiteral("conditionalFormatting"), QStringLiteral("dataValidations"), QStringLiteral("hyperlinks"),
            QStringLiteral("printOptions"), QStringLiteral("pageMargins"), QStringLiteral("pageSetup"),
            QStringLiteral("headerFooter"), QStringLiteral("rowBreaks"), QStringLiteral("colBreaks"),
            QStringLiteral("customProperties"), QStringLiteral("cellWatches"), QStringLiteral("ignoredErrors"),
            QStringLiteral("smartTags"), QStringLiteral("drawing"), QStringLiteral("drawingHF"),
            QStringLiteral("picture"), QStringLiteral("oleObjects"), QStringLiteral("controls"),
            QStringLiteral("webPublishItems"), QStringLiteral("tableParts"), QStringLiteral("extLst")};
        for (const QString &name : xml::nodeNames(sroot)) {
            if (!allowedSheet.contains(name)) { warn(wb, QStringLiteral("Unsupported worksheet feature (%1)").arg(name)); }
        }
        for (const QString &badTag : {QStringLiteral("conditionalFormatting"), QStringLiteral("dataValidations"),
                                      QStringLiteral("hyperlinks"), QStringLiteral("drawing"), QStringLiteral("oleObjects"),
                                      QStringLiteral("controls"), QStringLiteral("tableParts"), QStringLiteral("extLst"),
                                      QStringLiteral("autoFilter"), QStringLiteral("sheetProtection")}) {
            if (xml::child(sroot, badTag.toUtf8().constData())) warn(wb, QStringLiteral("Unsupported worksheet feature (%1)").arg(badTag));
        }
        if (xmlNodePtr merges = xml::child(sroot, "mergeCells")) {
            for (xmlNodePtr mc : xml::children(merges, "mergeCell")) sheet.merges << xml::attr(mc, "ref");
        }
        int rowIdx = -1;
        for (xmlNodePtr rn : xml::children(sheetData, "row")) {
            QString rAttr = xml::attr(rn, "r");
            bool ok = false; int parsed = rAttr.toInt(&ok);
            rowIdx = (ok && parsed > 0) ? parsed - 1 : rowIdx + 1;
            if (xml::hasAnyChildOtherThan(rn, {QStringLiteral("c")})) {
                warn(wb, QStringLiteral("Unsupported row feature"));
            }
            for (xmlNodePtr cn : xml::children(rn, "c")) parseCell(wb, sheet, cn, rowIdx, shared, sdoc);
        }
        xmlFreeDoc(sdoc);
        wb.sheets << sheet;
    }
    xmlFreeDoc(wbDoc);
    if (wb.sheets.isEmpty()) { wb.error = QStringLiteral("The workbook has no readable sheets."); return false; }
    wb.fromPackage = true;
    wb.opened = true;
    if (!wb.readOnly) wb.recalculate();
    return true;
}

} // namespace flux::xlsx
