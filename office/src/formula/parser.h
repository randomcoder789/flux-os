#pragma once
#include "formula/lexer.h"
#include <QString>
#include <QVector>
#include <memory>

namespace flux::formula {

struct Node {
    enum Kind { Number, Text, Bool, Error, Ref, Range, Unary, Binary, Func } kind = Number;
    double number = 0;
    QString text;
    bool boolean = false;
    QString sheet;
    int row = 0, col = 0;
    int row2 = 0, col2 = 0;
    QVector<std::shared_ptr<Node>> args;
};

class Parser {
public:
    explicit Parser(const QVector<Token> &tokens);
    std::shared_ptr<Node> parse(QString *error = nullptr, bool *unsupported = nullptr);
private:
    const QVector<Token> &m_t;
    int m_i = 0;
    const Token &cur() const;
    bool accept(TokType t, const QString &op = QString());
    std::shared_ptr<Node> expr(int minPrec);
    std::shared_ptr<Node> unary();
    std::shared_ptr<Node> primary();
    std::shared_ptr<Node> makeRef(const QString &name, const QString &sheet);
};

} // namespace flux::formula
