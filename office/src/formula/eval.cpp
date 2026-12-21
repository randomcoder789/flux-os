#include "formula/eval.h"
#include "formula/functions.h"
#include "formula/lexer.h"
#include "formula/parser.h"
#include <memory>
#include <functional>
#include <cmath>

namespace flux::formula {

namespace {

class Evaluator {
public:
    Evaluator(EvalContext &ctx, const QString &sheet) : m_ctx(ctx), m_sheet(sheet) {}

    Value eval(const std::shared_ptr<Node> &n, bool *unsupported = nullptr, QString *message = nullptr)
    {
        if (!n) return Value::err(QStringLiteral("#VALUE!"));
        switch (n->kind) {
        case Node::Number: return Value::num(n->number);
        case Node::Text: return Value::str(n->text);
        case Node::Bool: return Value::makeBool(n->boolean);
        case Node::Error: return Value::err(n->text);
        case Node::Ref: {
            QString sheet = n->sheet.isEmpty() ? m_sheet : n->sheet;
            if (m_ctx.sheetIndex(sheet) < 0) return Value::err(QStringLiteral("#REF!"));
            if (m_ctx.cellUnsupported(sheet, n->row, n->col)) {
                if (unsupported) *unsupported = true;
                if (message) *message = QStringLiteral("Depends on a cell that is not recalculated");
                return Value::err(QStringLiteral("#VALUE!"));
            }
            return m_ctx.cellValue(sheet, n->row, n->col);
        }
        case Node::Range: {
            QString sheet = n->sheet.isEmpty() ? m_sheet : n->sheet;
            if (m_ctx.sheetIndex(sheet) < 0) return Value::err(QStringLiteral("#REF!"));
            int r1 = qMin(n->row, n->row2), r2 = qMax(n->row, n->row2);
            int c1 = qMin(n->col, n->col2), c2 = qMax(n->col, n->col2);
            if (qint64(r2 - r1 + 1) * (c2 - c1 + 1) > 200000) {
                if (unsupported) *unsupported = true;
                if (message) *message = QStringLiteral("Range is too large");
                return Value::err(QStringLiteral("#VALUE!"));
            }
            // Range is only valid as a function argument; evalArg handles it.
            return Value::err(QStringLiteral("#VALUE!"));
        }
        case Node::Unary: {
            Value v = eval(n->args[0], unsupported, message);
            if (v.isError() || (unsupported && *unsupported)) return v;
            double d = 0; if (!valueToNumber(v, &d)) return Value::err(QStringLiteral("#VALUE!"));
            return Value::num(n->text == QLatin1String("-") ? -d : d);
        }
        case Node::Binary: {
            if (n->text == QLatin1String("%")) {
                Value v = eval(n->args[0], unsupported, message);
                double d = 0; if (!valueToNumber(v, &d)) return Value::err(QStringLiteral("#VALUE!"));
                return Value::num(d / 100.0);
            }
            Value a = eval(n->args[0], unsupported, message);
            Value b = eval(n->args[1], unsupported, message);
            if (a.isError()) return a;
            if (b.isError()) return b;
            if (unsupported && *unsupported) return Value::err(QStringLiteral("#VALUE!"));
            if (n->text == QLatin1String("&")) return Value::str(valueToText(a) + valueToText(b));
            if (n->text == QLatin1String("=") || n->text == QLatin1String("<>") || n->text == QLatin1String("<")
                || n->text == QLatin1String(">") || n->text == QLatin1String("<=") || n->text == QLatin1String(">=")) {
                int c = 0;
                if (a.type == Value::Number && b.type == Value::Number)
                    c = a.number < b.number ? -1 : (a.number > b.number ? 1 : 0);
                else {
                    QString x = valueToText(a).toLower(), y = valueToText(b).toLower();
                    c = x.compare(y);
                }
                bool res = n->text == QLatin1String("=") ? c == 0 : n->text == QLatin1String("<>") ? c != 0 :
                           n->text == QLatin1String("<") ? c < 0 : n->text == QLatin1String(">") ? c > 0 :
                           n->text == QLatin1String("<=") ? c <= 0 : c >= 0;
                return Value::makeBool(res);
            }
            double x = 0, y = 0;
            if (!valueToNumber(a, &x) || !valueToNumber(b, &y)) return Value::err(QStringLiteral("#VALUE!"));
            if (n->text == QLatin1String("+")) return Value::num(x + y);
            if (n->text == QLatin1String("-")) return Value::num(x - y);
            if (n->text == QLatin1String("*")) return Value::num(x * y);
            if (n->text == QLatin1String("/")) return y == 0 ? Value::err(QStringLiteral("#DIV/0!")) : Value::num(x / y);
            if (n->text == QLatin1String("^")) return Value::num(std::pow(x, y));
            return Value::err(QStringLiteral("#VALUE!"));
        }
        case Node::Func: return evalFunc(n, unsupported, message);
        }
        return Value::err(QStringLiteral("#VALUE!"));
    }

    Arg evalArg(const std::shared_ptr<Node> &n, bool *unsupported, QString *message)
    {
        Arg a;
        if (n && n->kind == Node::Range) {
            QString sheet = n->sheet.isEmpty() ? m_sheet : n->sheet;
            if (m_ctx.sheetIndex(sheet) < 0) { a.value = Value::err(QStringLiteral("#REF!")); return a; }
            int r1 = qMin(n->row, n->row2), r2 = qMax(n->row, n->row2);
            int c1 = qMin(n->col, n->col2), c2 = qMax(n->col, n->col2);
            if (qint64(r2 - r1 + 1) * (c2 - c1 + 1) > 200000) {
                a.unsupported = true; a.message = QStringLiteral("Range is too large");
                return a;
            }
            a.isRange = true;
            for (int r = r1; r <= r2; ++r) {
                QVector<Value> row;
                for (int c = c1; c <= c2; ++c) {
                    if (m_ctx.cellUnsupported(sheet, r, c)) { a.unsupported = true; a.message = QStringLiteral("Depends on a cell that is not recalculated"); row << Value::err(QStringLiteral("#VALUE!")); continue; }
                    row << m_ctx.cellValue(sheet, r, c);
                }
                a.grid << row;
            }
            return a;
        }
        if (n && n->kind == Node::Ref) {
            QString sheet = n->sheet.isEmpty() ? m_sheet : n->sheet;
            if (m_ctx.sheetIndex(sheet) < 0) { a.value = Value::err(QStringLiteral("#REF!")); return a; }
            if (m_ctx.cellUnsupported(sheet, n->row, n->col)) { a.unsupported = true; a.message = QStringLiteral("Depends on a cell that is not recalculated"); return a; }
            a.value = m_ctx.cellValue(sheet, n->row, n->col);
            return a;
        }
        a.value = eval(n, unsupported, message);
        return a;
    }

    Value evalFunc(const std::shared_ptr<Node> &n, bool *unsupported, QString *message)
    {
        const QString &name = n->text;
        if (!isKnownFunction(name)) {
            if (unsupported) *unsupported = true;
            if (message) *message = QStringLiteral("Function %1 is not supported").arg(name);
            return Value::err(QStringLiteral("#VALUE!"));
        }
        // Lazy forms: do not evaluate an unused branch.
        if (name == QLatin1String("IF")) {
            if (n->args.size() < 2) return Value::err(QStringLiteral("#VALUE!"));
            Value c = eval(n->args[0], unsupported, message);
            if (c.isError()) return c;
            double d = 0; bool truth = false;
            if (c.type == Value::Bool) truth = c.boolean;
            else if (valueToNumber(c, &d)) truth = d != 0;
            if (truth) return eval(n->args[1], unsupported, message);
            return n->args.size() >= 3 ? eval(n->args[2], unsupported, message) : Value::makeBool(false);
        }
        if (name == QLatin1String("IFERROR") || name == QLatin1String("IFNA")) {
            if (n->args.size() < 2) return Value::err(QStringLiteral("#VALUE!"));
            bool innerUnsupported = false; QString innerMessage;
            Value v = eval(n->args[0], &innerUnsupported, &innerMessage);
            if (innerUnsupported) {
                if (unsupported) *unsupported = true;
                if (message) *message = innerMessage;
                return v;
            }
            if (v.isError() && (name == QLatin1String("IFERROR") || v.error == QLatin1String("#N/A")))
                return eval(n->args[1], unsupported, message);
            return v;
        }
        QVector<Arg> args;
        for (const auto &a : n->args) {
            Arg av = evalArg(a, unsupported, message);
            if (av.unsupported) { if (unsupported) *unsupported = true; if (message && message->isEmpty()) *message = av.message; return Value::err(QStringLiteral("#VALUE!")); }
            args << av;
        }
        EvalResult r = callFunction(name, args, m_ctx);
        if (r.unsupported) {
            if (unsupported) *unsupported = true;
            if (message) *message = r.message;
        }
        return r.value;
    }

private:
    EvalContext &m_ctx;
    QString m_sheet;
};

} // namespace

EvalResult evaluateFormula(const QString &formula, const QString &sheet, EvalContext &ctx)
{
    EvalResult res;
    QString f = formula.trimmed();
    if (f.startsWith(QLatin1Char('='))) f = f.mid(1);
    QString err;
    bool unsupported = false;
    QVector<Token> tokens = tokenize(f, &err, &unsupported);
    if (unsupported || tokens.isEmpty()) {
        res.unsupported = true;
        res.message = err.isEmpty() ? QStringLiteral("Unsupported formula") : err;
        res.value = Value::err(QStringLiteral("#VALUE!"));
        return res;
    }
    Parser p(tokens);
    auto ast = p.parse(&err, &unsupported);
    if (unsupported || !ast) {
        res.unsupported = true;
        res.message = err.isEmpty() ? QStringLiteral("Unsupported formula") : err;
        res.value = Value::err(QStringLiteral("#VALUE!"));
        return res;
    }
    // Check functions before evaluating so an empty branch cannot hide an unknown function.
    std::function<bool(const std::shared_ptr<Node>&, QString*)> check = [&](const std::shared_ptr<Node> &n, QString *msg) -> bool {
        if (!n) return true;
        if (n->kind == Node::Func) {
            if (!isKnownFunction(n->text)) { if (msg) *msg = QStringLiteral("Function %1 is not supported").arg(n->text); return false; }
            for (const auto &a : n->args) if (!check(a, msg)) return false;
        }
        for (const auto &a : n->args) if (a && n->kind != Node::Func && !check(a, msg)) return false;
        return true;
    };
    QString msg;
    if (!check(ast, &msg)) {
        res.unsupported = true; res.message = msg; res.value = Value::err(QStringLiteral("#VALUE!"));
        return res;
    }
    // Reject whole-column / whole-row references (A:A, 1:1) with unsupported, not an error.
    std::function<bool(const std::shared_ptr<Node>&)> refOk = [&](const std::shared_ptr<Node> &n) {
        if (!n) return true;
        if (n->kind == Node::Ref && n->text == QLatin1String("#REF!")) return false;
        for (const auto &a : n->args) if (!refOk(a)) return false;
        return true;
    };
    if (!refOk(ast)) { res.unsupported = true; res.message = QStringLiteral("Unsupported reference"); res.value = Value::err(QStringLiteral("#REF!")); return res; }
    Evaluator ev(ctx, sheet);
    bool evalUnsupported = false;
    QString evalMessage;
    res.value = ev.eval(ast, &evalUnsupported, &evalMessage);
    res.unsupported = evalUnsupported;
    res.message = evalMessage;
    return res;
}

} // namespace flux::formula
