#pragma once
#include <QString>
#include <QVector>

namespace flux::formula {

struct Value {
    enum Type { Empty, Number, Text, Bool, Error } type = Empty;
    double number = 0;
    QString text;
    bool boolean = false;
    QString error;

    static Value empty() { return Value(); }
    static Value num(double v) { Value x; x.type = Number; x.number = v; return x; }
    static Value str(const QString &v) { Value x; x.type = Text; x.text = v; return x; }
    static Value makeBool(bool v) { Value x; x.type = Bool; x.boolean = v; return x; }
    static Value err(const QString &code) { Value x; x.type = Error; x.error = code; return x; }
    bool isError() const { return type == Error; }
};

struct EvalResult {
    Value value;
    bool unsupported = false;
    QString message;
};

class EvalContext {
public:
    virtual ~EvalContext() = default;
    virtual Value cellValue(const QString &sheet, int row, int col) = 0;
    virtual bool cellUnsupported(const QString &sheet, int row, int col) = 0;
    virtual int sheetIndex(const QString &name) = 0;
    virtual QString sheetName(int index) = 0;
    virtual int currentRow() const = 0;
    virtual int currentCol() const = 0;
};

EvalResult evaluateFormula(const QString &formula, const QString &sheet, EvalContext &ctx);
bool isValidCellReference(const QString &text, int *row, int *col);
bool isKnownFunction(const QString &name);

} // namespace flux::formula
