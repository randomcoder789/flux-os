#include "formula/functions.h"
#include <QDate>
#include <QDateTime>
#include <QRegularExpression>
#include <QSet>
#include <QtMath>
#include <QString>
#include <QStringList>
#include <QTime>
#include <algorithm>
#include <cmath>

namespace flux::formula {

QString valueToText(const Value &v)
{
    switch (v.type) {
    case Value::Empty: return QString();
    case Value::Number: {
        double d = v.number;
        if (std::fabs(d - std::round(d)) < 1e-10 && std::fabs(d) < 1e15)
            return QString::number(qint64(std::llround(d)));
        return QString::number(d, 'g', 12);
    }
    case Value::Text: return v.text;
    case Value::Bool: return v.boolean ? QStringLiteral("TRUE") : QStringLiteral("FALSE");
    case Value::Error: return v.error;
    }
    return QString();
}

bool valueToNumber(const Value &v, double *out)
{
    switch (v.type) {
    case Value::Number: *out = v.number; return true;
    case Value::Bool: *out = v.boolean ? 1 : 0; return true;
    case Value::Empty: *out = 0; return true;
    case Value::Text: {
        bool ok = false; double d = v.text.trimmed().toDouble(&ok);
        if (ok) *out = d;
        return ok;
    }
    case Value::Error: return false;
    }
    return false;
}

static QVector<Value> flat(const QVector<Arg> &args, int from = 0)
{
    QVector<Value> out;
    for (int i = from; i < args.size(); ++i) {
        if (args[i].isRange) {
            for (const auto &row : args[i].grid)
                for (const auto &v : row) out << v;
        } else {
            out << args[i].value;
        }
    }
    return out;
}

static Value firstError(const QVector<Arg> &args)
{
    for (const auto &a : args) {
        if (!a.isRange && a.value.isError()) return a.value;
    }
    return Value();
}

static QVector<double> numbersFrom(const QVector<Arg> &args)
{
    QVector<double> out;
    for (const auto &v : flat(args)) {
        if (v.type == Value::Number) out << v.number;
        else if (v.type == Value::Bool) out << (v.boolean ? 1 : 0);
        else if (v.type == Value::Text) {
            bool ok = false;
            double d = v.text.trimmed().toDouble(&ok);
            if (ok) out << d;
        }
    }
    return out;
}

static bool toBool(const Value &v, bool *ok = nullptr)
{
    if (ok) *ok = true;
    switch (v.type) {
    case Value::Bool: return v.boolean;
    case Value::Number: return v.number != 0;
    case Value::Empty: return false;
    case Value::Text:
        if (v.text.compare(QLatin1String("TRUE"), Qt::CaseInsensitive) == 0) return true;
        if (v.text.compare(QLatin1String("FALSE"), Qt::CaseInsensitive) == 0) return false;
        if (ok) *ok = false;
        return false;
    case Value::Error: if (ok) *ok = false; return false;
    }
    return false;
}

static int compareValues(const Value &a, const Value &b)
{
    if (a.type == Value::Number && b.type == Value::Number)
        return a.number < b.number ? -1 : (a.number > b.number ? 1 : 0);
    if (a.type == Value::Bool && b.type == Value::Bool)
        return a.boolean == b.boolean ? 0 : (a.boolean ? 1 : -1);
    if (a.type == Value::Empty && b.type == Value::Number) return compareValues(Value::num(0), b);
    if (b.type == Value::Empty && a.type == Value::Number) return compareValues(a, Value::num(0));
    if (a.type == Value::Empty && b.type == Value::Text) return compareValues(Value::str(QString()), b);
    if (b.type == Value::Empty && a.type == Value::Text) return compareValues(a, Value::str(QString()));
    QString x = valueToText(a).toLower(), y = valueToText(b).toLower();
    return x.compare(y);
}

static bool matchCriterion(const Value &v, const Value &crit)
{
    QString op = QStringLiteral("=");
    QString target = valueToText(crit);
    for (const QString &candidate : {QStringLiteral(">="), QStringLiteral("<="), QStringLiteral("<>"), QStringLiteral(">"), QStringLiteral("<"), QStringLiteral("=")}) {
        if (target.startsWith(candidate)) { op = candidate; target = target.mid(candidate.size()); break; }
    }
    double cn = 0; bool critNum = false;
    if (crit.type == Value::Number) { critNum = true; cn = crit.number; }
    else if (target.trimmed().toDouble(&critNum)) { cn = target.trimmed().toDouble(); }
    bool isNum = false; double vn = 0;
    if (critNum && (v.type == Value::Number || (v.type == Value::Text && valueToNumber(v, &vn)))) {
        if (v.type == Value::Number) vn = v.number;
        isNum = true;
    }
    if (isNum) {
        if (op == QLatin1String("=")) return std::fabs(vn - cn) < 1e-10;
        if (op == QLatin1String("<>")) return std::fabs(vn - cn) >= 1e-10;
        if (op == QLatin1String(">")) return vn > cn;
        if (op == QLatin1String("<")) return vn < cn;
        if (op == QLatin1String(">=")) return vn >= cn;
        if (op == QLatin1String("<=")) return vn <= cn;
    }
    QString vs = valueToText(v).toLower();
    QString ts = target.toLower();
    bool wild = ts.contains(QLatin1Char('*')) || ts.contains(QLatin1Char('?'));
    if (wild) {
        QString rx = QRegularExpression::escape(ts);
        rx.replace(QLatin1String("\\*"), QLatin1String(".*")).replace(QLatin1String("\\?"), QLatin1String("."));
        bool m = QRegularExpression(QLatin1Char('^') + rx + QLatin1Char('$'),
                                    QRegularExpression::CaseInsensitiveOption).match(vs).hasMatch();
        return op == QLatin1String("<>") ? !m : m;
    }
    int c = vs.compare(ts);
    if (op == QLatin1String("=")) return c == 0;
    if (op == QLatin1String("<>")) return c != 0;
    if (op == QLatin1String(">")) return c > 0;
    if (op == QLatin1String("<")) return c < 0;
    if (op == QLatin1String(">=")) return c >= 0;
    if (op == QLatin1String("<=")) return c <= 0;
    return false;
}

static Value cellAtArg(const Arg &a, int r, int c)
{
    if (r < 0 || r >= a.grid.size() || c < 0 || c >= a.grid[r].size()) return Value::empty();
    return a.grid[r][c];
}

static bool rangeFromArg(const Arg &a, int *rows, int *cols)
{
    *rows = a.grid.size();
    *cols = 0;
    for (const auto &r : a.grid) *cols = qMax(*cols, r.size());
    return *rows > 0 && *cols > 0;
}

static QDate serialDate(double serial)
{
    QDate base(1899, 12, 30);
    return base.addDays(qint64(std::floor(serial)));
}

static double dateSerial(const QDate &d)
{
    return double(QDate(1899, 12, 30).daysTo(d));
}

static QString formatNumber(double num, const QString &fmt)
{
    QString f = fmt;
    int decimals = 0;
    int dot = f.indexOf(QLatin1Char('.'));
    if (dot >= 0) {
        int j = dot + 1;
        while (j < f.size() && (f[j] == QLatin1Char('0') || f[j] == QLatin1Char('#'))) { ++decimals; ++j; }
    }
    bool percent = f.contains(QLatin1Char('%'));
    if (percent) num *= 100;
    QString out = QString::number(num, 'f', decimals);
    if (f.contains(QLatin1Char(','))) {
        bool neg = out.startsWith(QLatin1Char('-'));
        if (neg) out = out.mid(1);
        int dpos = out.indexOf(QLatin1Char('.'));
        QString ip = dpos < 0 ? out : out.left(dpos);
        QString rest = dpos < 0 ? QString() : out.mid(dpos);
        for (int i = ip.size() - 3; i > 0; i -= 3) ip.insert(i, QLatin1Char(','));
        out = (neg ? QStringLiteral("-") : QString()) + ip + rest;
    }
    if (percent) out += QLatin1Char('%');
    if (f.startsWith(QLatin1Char('$'))) out = QLatin1Char('$') + out;
    return out;
}

static double pvFactor(double rate, double nper)
{
    if (std::fabs(rate) < 1e-12) return nper;
    return (std::pow(1 + rate, nper) - 1) / rate;
}

EvalResult callFunction(const QString &name, const QVector<Arg> &args, EvalContext &ctx)
{
    for (const auto &a : args) {
        if (a.unsupported) { EvalResult r; r.unsupported = true; r.message = a.message; return r; }
    }
    Value err = firstError(args);
    auto ret = [](const Value &v) { EvalResult r; r.value = v; return r; };
    auto need = [&](int n) { return args.size() >= n; };
    auto numArg = [&](int i, double def = 0) {
        if (i >= args.size()) return def;
        double d = def; if (!valueToNumber(args[i].value, &d)) d = def; return d;
    };
    auto textArg = [&](int i) { return i < args.size() ? valueToText(args[i].value) : QString(); };

    if (err.isError()) return ret(err);
    if (name == QLatin1String("SUM") || name == QLatin1String("PRODUCT")) {
        double total = (name == QLatin1String("PRODUCT")) ? 1 : 0;
        for (double d : numbersFrom(args)) total = (name == QLatin1String("PRODUCT")) ? total * d : total + d;
        return ret(Value::num(total));
    }
    if (name == QLatin1String("AVERAGE")) {
        QVector<double> ns = numbersFrom(args);
        if (ns.isEmpty()) return ret(Value::err(QStringLiteral("#DIV/0!")));
        double s = 0; for (double d : ns) s += d;
        return ret(Value::num(s / ns.size()));
    }
    if (name == QLatin1String("MIN") || name == QLatin1String("MAX")) {
        QVector<double> ns = numbersFrom(args);
        if (ns.isEmpty()) return ret(Value::num(0));
        double v = ns[0];
        for (double d : ns) v = (name == QLatin1String("MIN")) ? qMin(v, d) : qMax(v, d);
        return ret(Value::num(v));
    }
    if (name == QLatin1String("COUNT")) return ret(Value::num(numbersFrom(args).size()));
    if (name == QLatin1String("COUNTA")) {
        int n = 0; for (const Value &v : flat(args)) if (v.type != Value::Empty) ++n;
        return ret(Value::num(n));
    }
    if (name == QLatin1String("COUNTBLANK")) {
        int n = 0; for (const Value &v : flat(args)) if (v.type == Value::Empty || (v.type == Value::Text && v.text.isEmpty())) ++n;
        return ret(Value::num(n));
    }
    if (name == QLatin1String("ABS") || name == QLatin1String("INT") || name == QLatin1String("SQRT") ||
        name == QLatin1String("ROUND") || name == QLatin1String("ROUNDUP") || name == QLatin1String("ROUNDDOWN")) {
        double x = numArg(0);
        if (name == QLatin1String("ABS")) return ret(Value::num(std::fabs(x)));
        if (name == QLatin1String("INT")) return ret(Value::num(std::floor(x)));
        if (name == QLatin1String("SQRT")) return ret(x < 0 ? Value::err(QStringLiteral("#NUM!")) : Value::num(std::sqrt(x)));
        double digits = numArg(1, 0); double p = std::pow(10, digits);
        if (name == QLatin1String("ROUND")) return ret(Value::num(std::round(x * p) / p));
        if (name == QLatin1String("ROUNDUP")) return ret(Value::num(std::ceil(x * p - 1e-12) / p));
        return ret(Value::num(std::floor(x * p + 1e-12) / p));
    }
    if (name == QLatin1String("MOD")) {
        double a = numArg(0), b = numArg(1);
        if (b == 0) return ret(Value::err(QStringLiteral("#DIV/0!")));
        return ret(Value::num(a - b * std::floor(a / b)));
    }
    if (name == QLatin1String("POWER")) return ret(Value::num(std::pow(numArg(0), numArg(1))));

    if (name == QLatin1String("SUMIF") || name == QLatin1String("AVERAGEIF")) {
        if (!need(2)) return ret(Value::err(QStringLiteral("#VALUE!")));
        bool sumIf = (name == QLatin1String("SUMIF"));
        const Arg &range = args[0];
        const Arg &crit = args[1];
        const Arg &sumRange = args.size() >= 3 ? args[2] : args[0];
        double total = 0; int count = 0;
        for (int r = 0; r < range.grid.size(); ++r) {
            for (int c = 0; c < range.grid[r].size(); ++c) {
                if (!matchCriterion(range.grid[r][c], crit.value)) continue;
                double v = 0;
                if (!valueToNumber(cellAtArg(sumRange, r, c), &v)) continue;
                total += v; ++count;
            }
        }
        if (!sumIf && count == 0) return ret(Value::err(QStringLiteral("#DIV/0!")));
        return ret(Value::num(sumIf ? total : total / count));
    }
    if (name == QLatin1String("SUMIFS") || name == QLatin1String("COUNTIFS") || name == QLatin1String("AVERAGEIFS")) {
        bool sumIfs = (name == QLatin1String("SUMIFS"));
        bool avgIfs = (name == QLatin1String("AVERAGEIFS"));
        if (!need(sumIfs || avgIfs ? 3 : 2)) return ret(Value::err(QStringLiteral("#VALUE!")));
        int pairStart = (sumIfs || avgIfs) ? 1 : 0;
        const Arg &sumRange = (sumIfs || avgIfs) ? args[0] : args[0];
        int rows = sumRange.grid.size(), cols = rows ? sumRange.grid[0].size() : 0;
        double total = 0; int count = 0;
        for (int r = 0; r < rows; ++r) {
            for (int c = 0; c < cols; ++c) {
                bool ok = true;
                for (int p = pairStart; p + 1 < args.size(); p += 2) {
                    if (!matchCriterion(cellAtArg(args[p], r, c), args[p + 1].value)) { ok = false; break; }
                }
                if (!ok) continue;
                if (sumIfs || avgIfs) {
                    double v = 0; if (valueToNumber(cellAtArg(sumRange, r, c), &v)) { total += v; ++count; }
                } else ++count;
            }
        }
        if (avgIfs && count == 0) return ret(Value::err(QStringLiteral("#DIV/0!")));
        return ret(Value::num(avgIfs ? total / count : (sumIfs ? total : count)));
    }
    if (name == QLatin1String("COUNTIF")) {
        if (!need(2)) return ret(Value::err(QStringLiteral("#VALUE!")));
        int n = 0;
        for (const Value &v : flat({args[0]})) if (matchCriterion(v, args[1].value)) ++n;
        return ret(Value::num(n));
    }
    if (name == QLatin1String("SUMPRODUCT")) {
        if (args.isEmpty()) return ret(Value::num(0));
        int rows = args[0].grid.size(), cols = rows ? args[0].grid[0].size() : 0;
        double total = 0;
        for (int r = 0; r < rows; ++r) for (int c = 0; c < cols; ++c) {
            double prod = 1;
            for (const Arg &a : args) {
                double v = 0; Value cv = cellAtArg(a, r, c);
                if (!valueToNumber(cv, &v)) { prod = 0; break; }
                prod *= v;
            }
            total += prod;
        }
        return ret(Value::num(total));
    }

    if (name == QLatin1String("AND") || name == QLatin1String("OR")) {
        bool isAnd = name == QLatin1String("AND");
        bool seen = false, acc = isAnd;
        for (const Value &v : flat(args)) {
            if (v.type == Value::Empty) continue;
            bool ok = true; bool b = toBool(v, &ok);
            if (!ok) return ret(Value::err(QStringLiteral("#VALUE!")));
            acc = isAnd ? (acc && b) : (acc || b); seen = true;
        }
        return ret(Value::num(seen ? (acc ? 1 : 0) : 0));
    }
    if (name == QLatin1String("NOT")) { bool ok = true; bool b = toBool(args.value(0).value, &ok); return ret(ok ? Value::makeBool(!b) : Value::err(QStringLiteral("#VALUE!"))); }
    if (name == QLatin1String("TRUE")) return ret(Value::makeBool(true));
    if (name == QLatin1String("FALSE")) return ret(Value::makeBool(false));
    if (name == QLatin1String("IFS")) {
        for (int i = 0; i + 1 < args.size(); i += 2) {
            bool ok = true; bool b = toBool(args[i].value, &ok);
            if (ok && b) return ret(args[i + 1].value);
        }
        return ret(Value::err(QStringLiteral("#N/A")));
    }

    if (name == QLatin1String("CONCAT") || name == QLatin1String("CONCATENATE")) {
        QString s; for (const Value &v : flat(args)) s += valueToText(v); return ret(Value::str(s));
    }
    if (name == QLatin1String("TEXTJOIN")) {
        QString sep = textArg(0); bool ignore = true; toBool(args.value(1).value, &ignore);
        QStringList parts; for (const Value &v : flat(args, 2)) {
            QString s = valueToText(v); if (ignore && s.isEmpty()) continue; parts << s;
        }
        return ret(Value::str(parts.join(sep)));
    }
    if (name == QLatin1String("LEFT") || name == QLatin1String("RIGHT")) {
        QString s = textArg(0); int n = int(numArg(1, 1)); if (n < 0) return ret(Value::err(QStringLiteral("#VALUE!")));
        if (n > s.size()) n = s.size();
        return ret(Value::str(name == QLatin1String("LEFT") ? s.left(n) : s.right(n)));
    }
    if (name == QLatin1String("MID")) {
        QString s = textArg(0); int start = int(numArg(1, 1)) - 1; int n = int(numArg(2, 0));
        if (start < 0 || n < 0) return ret(Value::err(QStringLiteral("#VALUE!")));
        return ret(Value::str(s.mid(start, n)));
    }
    if (name == QLatin1String("LEN")) return ret(Value::num(textArg(0).size()));
    if (name == QLatin1String("LOWER")) return ret(Value::str(textArg(0).toLower()));
    if (name == QLatin1String("UPPER")) return ret(Value::str(textArg(0).toUpper()));
    if (name == QLatin1String("TRIM")) return ret(Value::str(textArg(0).simplified()));
    if (name == QLatin1String("FIND") || name == QLatin1String("SEARCH")) {
        QString needle = textArg(0), hay = textArg(1); int start = int(numArg(2, 1)) - 1;
        if (start < 0) return ret(Value::err(QStringLiteral("#VALUE!")));
        int pos = hay.indexOf(needle, start, name == QLatin1String("SEARCH") ? Qt::CaseInsensitive : Qt::CaseSensitive);
        return ret(pos < 0 ? Value::err(QStringLiteral("#VALUE!")) : Value::num(pos + 1));
    }
    if (name == QLatin1String("SUBSTITUTE")) {
        QString s = textArg(0), old = textArg(1), neu = textArg(2);
        if (old.isEmpty()) return ret(Value::str(s));
        if (!need(4)) return ret(Value::str(s.replace(old, neu)));
        int which = int(numArg(3, 1)); int idx = -1;
        for (int i = 0; i < which; ++i) { idx = s.indexOf(old, idx + 1); if (idx < 0) break; }
        if (idx >= 0) s.replace(idx, old.size(), neu);
        return ret(Value::str(s));
    }
    if (name == QLatin1String("REPLACE")) {
        QString s = textArg(0); int start = int(numArg(1, 1)) - 1; int n = int(numArg(2, 0));
        if (start < 0 || n < 0) return ret(Value::err(QStringLiteral("#VALUE!")));
        return ret(Value::str(s.replace(start, n, textArg(3))));
    }
    if (name == QLatin1String("TEXT")) {
        if (args.isEmpty()) return ret(Value::str(QString()));
        double d = 0; if (valueToNumber(args[0].value, &d)) return ret(Value::str(formatNumber(d, textArg(1))));
        return ret(Value::str(textArg(0)));
    }
    if (name == QLatin1String("VALUE")) {
        double d = 0; if (valueToNumber(Value::str(textArg(0)), &d)) return ret(Value::num(d));
        return ret(Value::err(QStringLiteral("#VALUE!")));
    }
    if (name == QLatin1String("EXACT")) return ret(Value::makeBool(textArg(0) == textArg(1)));

    if (name == QLatin1String("ROW")) return ret(Value::num(ctx.currentRow() + 1));
    if (name == QLatin1String("COLUMN")) return ret(Value::num(ctx.currentCol() + 1));
    if (name == QLatin1String("ROWS") || name == QLatin1String("COLUMNS")) {
        if (args.isEmpty()) return ret(Value::num(1));
        int r, c; rangeFromArg(args[0], &r, &c);
        return ret(Value::num(name == QLatin1String("ROWS") ? qMax(r, 1) : qMax(c, 1)));
    }
    if (name == QLatin1String("CHOOSE")) {
        int idx = int(numArg(0, 1)); if (idx < 1 || idx >= args.size()) return ret(Value::err(QStringLiteral("#VALUE!")));
        return ret(args[idx].value);
    }
    if (name == QLatin1String("VLOOKUP") || name == QLatin1String("HLOOKUP")) {
        if (!need(3)) return ret(Value::err(QStringLiteral("#VALUE!")));
        bool vlookup = name == QLatin1String("VLOOKUP");
        const Arg &table = args[1];
        int idx = int(numArg(2, 1)); bool approx = true; if (args.size() >= 4) { approx = true; toBool(args[3].value, &approx); }
        int rows, cols; rangeFromArg(table, &rows, &cols);
        if (!vlookup) std::swap(rows, cols);
        if (idx < 1 || idx > (vlookup ? cols : rows)) return ret(Value::err(QStringLiteral("#REF!")));
        int best = -1;
        if (vlookup) {
            for (int r = 0; r < rows; ++r) {
                int cmp = compareValues(cellAtArg(table, r, 0), args[0].value);
                if (cmp == 0) { best = r; break; }
                if (approx && cmp < 0) best = r;
            }
            return best < 0 ? ret(Value::err(QStringLiteral("#N/A"))) : ret(cellAtArg(table, best, idx - 1));
        }
        for (int c = 0; c < cols; ++c) {
            int cmp = compareValues(cellAtArg(table, 0, c), args[0].value);
            if (cmp == 0) { best = c; break; }
            if (approx && cmp < 0) best = c;
        }
        return best < 0 ? ret(Value::err(QStringLiteral("#N/A"))) : ret(cellAtArg(table, idx - 1, best));
    }
    if (name == QLatin1String("INDEX")) {
        if (!need(2)) return ret(Value::err(QStringLiteral("#VALUE!")));
        int r = int(numArg(1, 1)) - 1, c = args.size() >= 3 ? int(numArg(2, 1)) - 1 : 0;
        int rows, cols; rangeFromArg(args[0], &rows, &cols);
        if (r < 0) r = 0;
        if (c < 0) c = 0;
        if (r >= rows || c >= cols) return ret(Value::err(QStringLiteral("#REF!")));
        return ret(cellAtArg(args[0], r, c));
    }
    if (name == QLatin1String("MATCH")) {
        if (!need(2)) return ret(Value::err(QStringLiteral("#VALUE!")));
        int type = args.size() >= 3 ? int(numArg(2, 1)) : 1;
        QVector<Value> vals = flat({args[1]});
        int best = -1;
        for (int i = 0; i < vals.size(); ++i) {
            int cmp = compareValues(vals[i], args[0].value);
            if (cmp == 0) { best = i; break; }
            if (type == 1 && cmp < 0) best = i;
            if (type == -1 && cmp > 0) best = i;
        }
        return best < 0 ? ret(Value::err(QStringLiteral("#N/A"))) : ret(Value::num(best + 1));
    }
    if (name == QLatin1String("XLOOKUP")) {
        if (!need(3)) return ret(Value::err(QStringLiteral("#VALUE!")));
        QVector<Value> keys = flat({args[1]}), vals = flat({args[2]});
        for (int i = 0; i < keys.size() && i < vals.size(); ++i)
            if (compareValues(keys[i], args[0].value) == 0) return ret(vals[i]);
        if (args.size() >= 4 && args[3].value.type != Value::Empty) return ret(args[3].value);
        return ret(Value::err(QStringLiteral("#N/A")));
    }

    if (name == QLatin1String("TODAY") || name == QLatin1String("NOW")) {
        QDateTime now = QDateTime::currentDateTime();
        double d = dateSerial(now.date());
        if (name == QLatin1String("NOW")) {
            QTime t = now.time();
            d += (t.msecsSinceStartOfDay() / 1000.0) / 86400.0;
        }
        return ret(Value::num(d));
    }
    if (name == QLatin1String("DATE")) {
        QDate d(int(numArg(0, 1900)), int(numArg(1, 1)), int(numArg(2, 1)));
        return ret(d.isValid() ? Value::num(dateSerial(d)) : Value::err(QStringLiteral("#NUM!")));
    }
    if (name == QLatin1String("YEAR") || name == QLatin1String("MONTH") || name == QLatin1String("DAY") ||
        name == QLatin1String("HOUR") || name == QLatin1String("MINUTE") || name == QLatin1String("SECOND")) {
        double serial = numArg(0); QDate d = serialDate(serial); double frac = serial - std::floor(serial);
        if (!d.isValid()) return ret(Value::err(QStringLiteral("#NUM!")));
        if (name == QLatin1String("YEAR")) return ret(Value::num(d.year()));
        if (name == QLatin1String("MONTH")) return ret(Value::num(d.month()));
        if (name == QLatin1String("DAY")) return ret(Value::num(d.day()));
        int secs = int(std::llround(frac * 86400.0)) % 86400;
        if (name == QLatin1String("HOUR")) return ret(Value::num(secs / 3600));
        if (name == QLatin1String("MINUTE")) return ret(Value::num((secs % 3600) / 60));
        return ret(Value::num(secs % 60));
    }
    if (name == QLatin1String("WEEKDAY")) {
        QDate d = serialDate(numArg(0)); int type = int(numArg(1, 1));
        if (!d.isValid()) return ret(Value::err(QStringLiteral("#NUM!")));
        int dow = d.dayOfWeek(); // 1 = Monday .. 7 = Sunday
        if (type == 1) return ret(Value::num(dow % 7 + 1));
        if (type == 2) return ret(Value::num(dow));
        if (type == 3) return ret(Value::num(dow - 1));
        return ret(Value::num(dow % 7 + 1));
    }
    if (name == QLatin1String("EDATE") || name == QLatin1String("EOMONTH")) {
        double serial = numArg(0); int months = int(numArg(1));
        QDate d = serialDate(serial); if (!d.isValid()) return ret(Value::err(QStringLiteral("#NUM!")));
        QDate e = d.addMonths(months);
        if (name == QLatin1String("EOMONTH")) e = QDate(e.year(), e.month(), e.daysInMonth());
        return ret(Value::num(dateSerial(e)));
    }
    if (name == QLatin1String("DAYS")) return ret(Value::num(std::floor(numArg(0)) - std::floor(numArg(1))));

    if (name == QLatin1String("ISBLANK") || name == QLatin1String("ISNUMBER") || name == QLatin1String("ISTEXT") ||
        name == QLatin1String("ISERROR") || name == QLatin1String("NA")) {
        if (name == QLatin1String("NA")) return ret(Value::err(QStringLiteral("#N/A")));
        Value v = args.value(0).value;
        if (name == QLatin1String("ISBLANK")) return ret(Value::makeBool(v.type == Value::Empty));
        if (name == QLatin1String("ISNUMBER")) return ret(Value::makeBool(v.type == Value::Number));
        if (name == QLatin1String("ISTEXT")) return ret(Value::makeBool(v.type == Value::Text));
        return ret(Value::makeBool(v.type == Value::Error));
    }
    if (name == QLatin1String("MEDIAN") || name == QLatin1String("STDEV.S") || name == QLatin1String("STDEV.P")
        || name == QLatin1String("VAR.S") || name == QLatin1String("VAR.P")) {
        QVector<double> ns = numbersFrom(args);
        if (ns.isEmpty()) return ret(Value::err(QStringLiteral("#DIV/0!")));
        double mean = 0; for (double d : ns) mean += d; mean /= ns.size();
        if (name == QLatin1String("MEDIAN")) {
            std::sort(ns.begin(), ns.end());
            double med = ns.size() % 2 ? ns[ns.size() / 2] : (ns[ns.size() / 2 - 1] + ns[ns.size() / 2]) / 2.0;
            return ret(Value::num(med));
        }
        double ss = 0; for (double d : ns) ss += (d - mean) * (d - mean);
        bool sample = name.endsWith(QLatin1String(".S"));
        if (sample && ns.size() < 2) return ret(Value::err(QStringLiteral("#DIV/0!")));
        double var = ss / (sample ? ns.size() - 1 : ns.size());
        return ret(Value::num(name.startsWith(QLatin1String("VAR")) ? var : std::sqrt(var)));
    }
    if (name == QLatin1String("LARGE") || name == QLatin1String("SMALL")) {
        QVector<double> ns = numbersFrom({args.value(0)});
        int k = int(numArg(1, 1));
        if (k < 1 || k > ns.size()) return ret(Value::err(QStringLiteral("#NUM!")));
        std::sort(ns.begin(), ns.end());
        return ret(Value::num(name == QLatin1String("LARGE") ? ns[ns.size() - k] : ns[k - 1]));
    }
    if (name == QLatin1String("RANK.EQ")) {
        double x = numArg(0); QVector<double> ns = numbersFrom({args.value(1)});
        bool asc = args.size() >= 3 && numArg(2) != 0;
        std::sort(ns.begin(), ns.end());
        int rank = 1;
        for (double d : ns) if (asc ? d < x : d > x) ++rank;
        return ret(Value::num(rank));
    }
    if (name == QLatin1String("PMT")) {
        double rate = numArg(0), nper = numArg(1), pv = numArg(2);
        double fv = numArg(3, 0); bool type = args.size() >= 5 && numArg(4) != 0;
        double f = std::pow(1 + rate, nper);
        double denom = (f - 1) / (rate == 0 ? 1 : rate);
        if (std::fabs(rate) < 1e-12) denom = nper;
        double factor = (1 + rate * (type ? 1 : 0));
        if (denom == 0) return ret(Value::err(QStringLiteral("#DIV/0!")));
        return ret(Value::num(-(pv * f + fv) / (denom * factor)));
    }
    if (name == QLatin1String("FV") || name == QLatin1String("PV")) {
        double rate = numArg(0), nper = numArg(1), pmt = numArg(2);
        double other = numArg(3, 0); bool type = args.size() >= 5 && numArg(4) != 0;
        double f = std::pow(1 + rate, nper);
        double ann = (std::fabs(rate) < 1e-12) ? nper : (f - 1) / rate;
        if (type) ann *= (1 + rate);
        if (name == QLatin1String("FV")) return ret(Value::num(-(other * f + pmt * ann)));
        if (f == 0) return ret(Value::err(QStringLiteral("#DIV/0!")));
        return ret(Value::num(-(other + pmt * ann) / f));
    }
    if (name == QLatin1String("NPV")) {
        double rate = numArg(0); double total = 0; int k = 1;
        for (const Value &v : flat(args, 1)) {
            double d = 0; if (valueToNumber(v, &d)) total += d / std::pow(1 + rate, k++);
        }
        return ret(Value::num(total));
    }

    EvalResult r;
    r.unsupported = true;
    r.message = QStringLiteral("Function %1 is not supported").arg(name);
    return r;
}

bool isKnownFunction(const QString &n)
{
    static const QSet<QString> names = {
        QStringLiteral("SUM"), QStringLiteral("SUMIF"), QStringLiteral("SUMIFS"), QStringLiteral("SUMPRODUCT"),
        QStringLiteral("PRODUCT"), QStringLiteral("ROUND"), QStringLiteral("ROUNDUP"), QStringLiteral("ROUNDDOWN"),
        QStringLiteral("INT"), QStringLiteral("ABS"), QStringLiteral("MOD"), QStringLiteral("POWER"), QStringLiteral("SQRT"),
        QStringLiteral("MIN"), QStringLiteral("MAX"), QStringLiteral("AVERAGE"), QStringLiteral("AVERAGEIF"),
        QStringLiteral("AVERAGEIFS"), QStringLiteral("COUNT"), QStringLiteral("COUNTA"), QStringLiteral("COUNTBLANK"),
        QStringLiteral("COUNTIF"), QStringLiteral("COUNTIFS"), QStringLiteral("IF"), QStringLiteral("AND"),
        QStringLiteral("OR"), QStringLiteral("NOT"), QStringLiteral("IFERROR"), QStringLiteral("IFNA"),
        QStringLiteral("TRUE"), QStringLiteral("FALSE"), QStringLiteral("IFS"), QStringLiteral("CONCAT"),
        QStringLiteral("CONCATENATE"), QStringLiteral("TEXTJOIN"), QStringLiteral("LEFT"), QStringLiteral("RIGHT"),
        QStringLiteral("MID"), QStringLiteral("LEN"), QStringLiteral("LOWER"), QStringLiteral("UPPER"),
        QStringLiteral("TRIM"), QStringLiteral("FIND"), QStringLiteral("SEARCH"), QStringLiteral("SUBSTITUTE"),
        QStringLiteral("REPLACE"), QStringLiteral("TEXT"), QStringLiteral("VALUE"), QStringLiteral("EXACT"),
        QStringLiteral("VLOOKUP"), QStringLiteral("HLOOKUP"), QStringLiteral("INDEX"), QStringLiteral("MATCH"),
        QStringLiteral("XLOOKUP"), QStringLiteral("CHOOSE"), QStringLiteral("ROW"), QStringLiteral("COLUMN"),
        QStringLiteral("ROWS"), QStringLiteral("COLUMNS"), QStringLiteral("TODAY"), QStringLiteral("NOW"),
        QStringLiteral("DATE"), QStringLiteral("YEAR"), QStringLiteral("MONTH"), QStringLiteral("DAY"),
        QStringLiteral("WEEKDAY"), QStringLiteral("EDATE"), QStringLiteral("EOMONTH"), QStringLiteral("DAYS"),
        QStringLiteral("HOUR"), QStringLiteral("MINUTE"), QStringLiteral("SECOND"), QStringLiteral("ISBLANK"),
        QStringLiteral("ISNUMBER"), QStringLiteral("ISTEXT"), QStringLiteral("ISERROR"), QStringLiteral("NA"),
        QStringLiteral("MEDIAN"), QStringLiteral("STDEV.S"), QStringLiteral("STDEV.P"), QStringLiteral("VAR.S"),
        QStringLiteral("VAR.P"), QStringLiteral("LARGE"), QStringLiteral("SMALL"), QStringLiteral("RANK.EQ"),
        QStringLiteral("PMT"), QStringLiteral("FV"), QStringLiteral("PV"), QStringLiteral("NPV")
    };
    return names.contains(n);
}

} // namespace flux::formula
