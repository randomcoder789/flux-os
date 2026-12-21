#include "docx/model.h"
#include "ooxml/xml.h"
#include <QFileInfo>

namespace flux::docx {

static void warn(DocModel &m, const QString &s)
{
    m.readOnly = true;
    if (!m.warnings.contains(s)) m.warnings << s;
}

static bool parseRun(xmlNodePtr r, DocModel &m, Run &run)
{
    run = Run();
    if (xml::hasAnyChildOtherThan(r, {QStringLiteral("rPr"), QStringLiteral("t"), QStringLiteral("tab"), QStringLiteral("br")})) {
        warn(m, QStringLiteral("Unsupported text formatting or object (for example an image, field, footnote or comment)"));
    }
    if (xmlNodePtr rPr = xml::child(r, "rPr")) {
        if (xml::hasAnyChildOtherThan(rPr, {QStringLiteral("b"), QStringLiteral("i"), QStringLiteral("u"), QStringLiteral("sz"), QStringLiteral("szCs"), QStringLiteral("color"), QStringLiteral("rFonts"), QStringLiteral("lang")})) {
            warn(m, QStringLiteral("Unsupported character formatting"));
        }
        run.bold = xml::child(rPr, "b") != nullptr;
        run.italic = xml::child(rPr, "i") != nullptr;
        run.underline = xml::child(rPr, "u") != nullptr;
        if (xmlNodePtr sz = xml::child(rPr, "sz")) {
            bool ok = false; int v = xml::attr(sz, "val").toInt(&ok);
            if (ok && v > 0) run.sizeHalfPts = v;
        }
        if (xmlNodePtr col = xml::child(rPr, "color")) run.color = xml::attr(col, "val");
    }
    for (xmlNodePtr n = r->children; n; n = n->next) {
        if (n->type != XML_ELEMENT_NODE) continue;
        QString name = QString::fromUtf8(reinterpret_cast<const char *>(n->name));
        if (name == QLatin1String("t")) run.text += xml::text(n);
        else if (name == QLatin1String("tab")) run.text += QLatin1Char('\t');
        else if (name == QLatin1String("br")) run.text += QLatin1Char('\n');
    }
    return true;
}

static bool parseParagraph(xmlNodePtr p, DocModel &m, Paragraph &para)
{
    para = Paragraph();
    if (xml::hasAnyChildOtherThan(p, {QStringLiteral("pPr"), QStringLiteral("r"), QStringLiteral("bookmarkStart"), QStringLiteral("bookmarkEnd"), QStringLiteral("proofErr")})) {
        warn(m, QStringLiteral("Unsupported paragraph content (for example a hyperlink, drawing, equation or tracked change)"));
    }
    if (xmlNodePtr pPr = xml::child(p, "pPr")) {
        if (xml::hasAnyChildOtherThan(pPr, {QStringLiteral("pStyle"), QStringLiteral("numPr"), QStringLiteral("jc"), QStringLiteral("rPr"), QStringLiteral("spacing"), QStringLiteral("ind"), QStringLiteral("keepNext"), QStringLiteral("keepLines"), QStringLiteral("pageBreakBefore"), QStringLiteral("outlineLvl")})) {
            warn(m, QStringLiteral("Unsupported paragraph layout (for example columns, frame or section break)"));
        }
        if (xmlNodePtr st = xml::child(pPr, "pStyle")) para.style = xml::attr(st, "val");
        if (xmlNodePtr jc = xml::child(pPr, "jc")) para.align = xml::attr(jc, "val");
        if (xmlNodePtr np = xml::child(pPr, "numPr")) {
            if (xmlNodePtr il = xml::child(np, "ilvl")) para.level = xml::attr(il, "val").toInt();
            if (xml::child(np, "numId")) {
                QString id = xml::attr(xml::child(np, "numId"), "val");
                if (!id.isEmpty() && id != QLatin1String("0")) {
                    // We cannot tell the list format without parsing numbering.xml.
                    para.bullet = true;
                }
            }
        }
    }
    for (xmlNodePtr n = p->children; n; n = n->next) {
        if (n->type != XML_ELEMENT_NODE) continue;
        QString name = QString::fromUtf8(reinterpret_cast<const char *>(n->name));
        if (name == QLatin1String("r")) {
            Run run;
            parseRun(n, m, run);
            para.runs << run;
        }
    }
    if (para.runs.isEmpty()) { Run r; r.text = QString(); para.runs << r; }
    return true;
}

static bool parseTable(xmlNodePtr tbl, DocModel &m, Table &table)
{
    table = Table();
    if (xml::hasAnyChildOtherThan(tbl, {QStringLiteral("tblPr"), QStringLiteral("tblGrid"), QStringLiteral("tr")})) {
        warn(m, QStringLiteral("Unsupported table feature (nested table, tracked change or custom table object)"));
    }
    for (xmlNodePtr tr : xml::children(tbl, "tr")) {
        if (xml::hasAnyChildOtherThan(tr, {QStringLiteral("trPr"), QStringLiteral("tc")})) warn(m, QStringLiteral("Unsupported table row feature"));
        QStringList row;
        for (xmlNodePtr tc : xml::children(tr, "tc")) {
            if (xml::hasAnyChildOtherThan(tc, {QStringLiteral("tcPr"), QStringLiteral("p")})) warn(m, QStringLiteral("Unsupported table cell content"));
            QStringList lines;
            for (xmlNodePtr p : xml::children(tc, "p")) {
                Paragraph para;
                parseParagraph(p, m, para);
                QString line;
                for (const Run &r : para.runs) line += r.text;
                lines << line;
            }
            row << lines.join(QLatin1Char('\n'));
        }
        table.rows << row;
    }
    return true;
}

bool readDocx(const QString &path, DocModel &model)
{
    model = DocModel();
    model.path = path;
    QString err;
    if (ooxml::Package::isEncryptedOoxml(path)) { model.error = QStringLiteral("This file is password-protected. Flux Office cannot open it."); return false; }
    if (!model.original.read(path, &err)) { model.error = QStringLiteral("Cannot open the file: ") + err; return false; }
    if (ooxml::Package::isMacroEnabled(model.original)) { model.error = QStringLiteral("Macro-enabled files are refused. Flux Office never runs macros."); return false; }
    QString contentType;
    QString main = ooxml::Package::mainPart(model.original, &err, &contentType);
    if (main.isEmpty()) { model.error = err; return false; }
    if (!contentType.contains(QLatin1String("wordprocessingml.document.main+xml"))) {
        model.error = QStringLiteral("This is not a standard .docx document."); return false;
    }
    QByteArray bytes = model.original.entry(main);
    bool hasDtd = false;
    xmlDocPtr doc = xml::parse(bytes, &err, &hasDtd);
    if (!doc) { model.error = err; return false; }
    if (hasDtd) { xmlFreeDoc(doc); model.error = QStringLiteral("Documents with a DTD are refused."); return false; }
    xmlNodePtr root = xmlDocGetRootElement(doc);
    xmlNodePtr body = xml::child(root, "body");
    if (!body) { xmlFreeDoc(doc); model.error = QStringLiteral("The document body is missing."); return false; }
    for (xmlNodePtr n = body->children; n; n = n->next) {
        if (n->type != XML_ELEMENT_NODE) continue;
        QString name = QString::fromUtf8(reinterpret_cast<const char *>(n->name));
        if (name == QLatin1String("p")) {
            Block b; b.kind = Block::Para;
            parseParagraph(n, model, b.para);
            model.blocks << b;
        } else if (name == QLatin1String("tbl")) {
            Block b; b.kind = Block::TableBlock;
            parseTable(n, model, b.table);
            model.blocks << b;
        } else if (name == QLatin1String("sectPr")) {
            if (xml::hasAnyChildOtherThan(n, {QStringLiteral("pgSz"), QStringLiteral("pgMar"), QStringLiteral("cols"), QStringLiteral("docGrid")})) {
                warn(model, QStringLiteral("Unsupported section layout"));
            }
            if (xmlNodePtr cols = xml::child(n, "cols")) {
                bool ok = false; int num = xml::attr(cols, "num").toInt(&ok);
                if (ok && num > 1) warn(model, QStringLiteral("Multi-column layout"));
            }
        } else if (name == QLatin1String("bookmarkStart") || name == QLatin1String("bookmarkEnd")) {
            // Harmless.
        } else {
            warn(model, QStringLiteral("Unsupported document content (%1)").arg(name));
        }
    }
    xmlFreeDoc(doc);
    if (model.blocks.isEmpty()) {
        Block b; b.kind = Block::Para;
        Paragraph p; Run r; p.runs << r; b.para = p; model.blocks << b;
    }
    model.fromPackage = true;
    model.opened = true;
    return true;
}

} // namespace flux::docx
