#pragma once
#include "formula/eval.h"
#include <QVector>

namespace flux::formula {

struct Arg {
    bool isRange = false;
    QVector<QVector<Value>> grid;
    Value value;
    bool unsupported = false;
    QString message;
};

EvalResult callFunction(const QString &name, const QVector<Arg> &args, EvalContext &ctx);
QString valueToText(const Value &v);
bool valueToNumber(const Value &v, double *out);

} // namespace flux::formula
