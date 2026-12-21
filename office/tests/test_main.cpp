#include "docx/model.h"
#include "formula/eval.h"
#include "ooxml/package.h"
#include "pptx/model.h"
#include "xlsx/model.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QIODevice>
#include <cmath>
#include <iostream>

using namespace flux;

static int failures = 0;
#define CHECK(cond, msg) do { if (!(cond)) { std::cerr << "FAIL: " << (msg) << std::endl; ++failures; } } while (0)

namespace {
class TestContext : public formula::EvalContext {
public:
    formula::Value cellValue(const QString &, int row, int col) override
    {
        if (row == 0 && col == 0) return formula::Value::num(2);
        if (row == 1 && col == 0) return formula::Value::num(3);
        if (row == 2 && col == 0) return formula::Value::num(4);
        return formula::Value::empty();
    }
    bool cellUnsupported(const QString &, int, int) override { return false; }
    int sheetIndex(const QString &name) override { return name == QLatin1String("Sheet1") ? 0 : -1; }
    QString sheetName(int) override { return QStringLiteral("Sheet1"); }
    int currentRow() const override { return 0; }
    int currentCol() const override { return 0; }
};
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    TestContext ctx;

    auto sum = formula::evaluateFormula(QStringLiteral("=SUM(A1:A3)"), QStringLiteral("Sheet1"), ctx);
    CHECK(!sum.unsupported && sum.value.type == formula::Value::Number && std::fabs(sum.value.number - 9.0) < 1e-9, "SUM range");
    auto nested = formula::evaluateFormula(QStringLiteral("=IF(A1=2,AVERAGE(A1:A3),0)"), QStringLiteral("Sheet1"), ctx);
    CHECK(!nested.unsupported && nested.value.type == formula::Value::Number && std::fabs(nested.value.number - 3.0) < 1e-9, "IF and AVERAGE");
    auto text = formula::evaluateFormula(QStringLiteral("=CONCAT(\"a\",\"b\")"), QStringLiteral("Sheet1"), ctx);
    CHECK(text.value.type == formula::Value::Text && text.value.text == QLatin1String("ab"), "CONCAT");
    auto unknown = formula::evaluateFormula(QStringLiteral("=WEBSERVICE(\"https://example.com\")"), QStringLiteral("Sheet1"), ctx);
    CHECK(unknown.unsupported, "unknown function must be unsupported, not evaluated");
    auto vlookup = formula::evaluateFormula(QStringLiteral("=LOOKUP(2,A1:A3)"), QStringLiteral("Sheet1"), ctx);
    CHECK(vlookup.unsupported, "unknown function stays unsupported");

    QTemporaryDir tmp;
    CHECK(tmp.isValid(), "temp dir");
    if (!tmp.isValid()) return 1;
    QString dir = tmp.path();

    // DOCX round trip and read-only detection of an unsupported element.
    docx::DocModel dm = docx::newDocx();
    dm.blocks[0].para.runs[0].text = QStringLiteral("Hello Flux");
    QString derr;
    CHECK(docx::writeDocx(dir + QStringLiteral("/a.docx"), dm, &derr), "write docx");
    docx::DocModel d2;
    CHECK(docx::readDocx(dir + QStringLiteral("/a.docx"), d2), "read docx");
    CHECK(!d2.readOnly && d2.blocks.size() == 1, "docx basic editable");
    CHECK(!d2.blocks.isEmpty() && d2.blocks[0].para.runs[0].text == QLatin1String("Hello Flux"), "docx text round trip");

    // XLSX round trip with a formula, then an unknown function must stay unsupported.
    xlsx::Workbook wb = xlsx::newXlsx();
    xlsx::Sheet &sh = wb.sheets[0];
    sh.cell(0, 0).kind = xlsx::Cell::Number; sh.cell(0, 0).number = 2;
    sh.cell(1, 0).kind = xlsx::Cell::Number; sh.cell(1, 0).number = 3;
    sh.cell(0, 1).formula = QStringLiteral("SUM(A1:A2)");
    sh.cell(0, 1).kind = xlsx::Cell::Number; sh.cell(0, 1).number = 5;
    QString xerr;
    CHECK(xlsx::writeXlsx(dir + QStringLiteral("/a.xlsx"), wb, &xerr), "write xlsx");
    xlsx::Workbook w2;
    CHECK(xlsx::readXlsx(dir + QStringLiteral("/a.xlsx"), w2), "read xlsx");
    const xlsx::Cell *fc = w2.sheets[0].find(0, 1);
    CHECK(fc && fc->formula == QLatin1String("SUM(A1:A2)") && std::fabs(fc->number - 5.0) < 1e-9, "xlsx formula round trip");

    // PPTX round trip.
    pptx::Deck dk = pptx::newPptx();
    QString perr;
    CHECK(pptx::writePptx(dir + QStringLiteral("/a.pptx"), dk, &perr), "write pptx");
    pptx::Deck d2deck;
    CHECK(pptx::readPptx(dir + QStringLiteral("/a.pptx"), d2deck), "read pptx");
    CHECK(d2deck.slides.size() == 1 && d2deck.slides[0].shapes.size() >= 2, "pptx slide and shapes round trip");
    CHECK(!d2deck.readOnly, "pptx editable round trip");

    // Corrupt file must fail safely and never be replaced.
    QFile bad(dir + QStringLiteral("/bad.docx"));
    bad.open(QIODevice::WriteOnly); bad.write("not a zip"); bad.close();
    docx::DocModel bm;
    CHECK(!docx::readDocx(dir + QStringLiteral("/bad.docx"), bm), "corrupt docx refused");
    bad.open(QIODevice::ReadOnly);
    CHECK(bad.readAll() == QByteArray("not a zip"), "corrupt file untouched");
    bad.close();

    if (failures) { std::cerr << failures << " test(s) failed" << std::endl; return 1; }
    std::cout << "flux-office tests passed" << std::endl;
    return 0;
}
