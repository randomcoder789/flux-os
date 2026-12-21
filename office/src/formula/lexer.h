#pragma once
#include <QString>
#include <QVector>

namespace flux::formula {

enum class TokType { Number, String, Ident, Op, LParen, RParen, Comma, Colon, Percent, Bang, End };

struct Token {
    TokType type = TokType::End;
    QString text;
    double number = 0;
};

QVector<Token> tokenize(const QString &input, QString *error = nullptr, bool *unsupported = nullptr);

} // namespace flux::formula
