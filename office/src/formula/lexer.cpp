#include "formula/lexer.h"
#include <QChar>

namespace flux::formula {

QVector<Token> tokenize(const QString &input, QString *error, bool *unsupported)
{
    QVector<Token> out;
    int i = 0;
    const int n = input.size();
    while (i < n) {
        QChar c = input[i];
        if (c.isSpace()) { ++i; continue; }
        if (c.isDigit() || (c == QLatin1Char('.') && i + 1 < n && input[i + 1].isDigit())) {
            int start = i;
            while (i < n && (input[i].isDigit() || input[i] == QLatin1Char('.'))) ++i;
            if (i < n && (input[i] == QLatin1Char('e') || input[i] == QLatin1Char('E'))) {
                int save = i;
                ++i;
                if (i < n && (input[i] == QLatin1Char('+') || input[i] == QLatin1Char('-'))) ++i;
                if (i < n && input[i].isDigit()) { while (i < n && input[i].isDigit()) ++i; }
                else i = save;
            }
            Token t; t.type = TokType::Number; t.text = input.mid(start, i - start);
            bool ok = false; t.number = t.text.toDouble(&ok);
            if (!ok) { if (error) *error = QStringLiteral("Bad number"); return {}; }
            out << t;
            continue;
        }
        if (c == QLatin1Char('"')) {
            ++i; QString s; bool closed = false;
            while (i < n) {
                if (input[i] == QLatin1Char('"')) {
                    if (i + 1 < n && input[i + 1] == QLatin1Char('"')) { s += QLatin1Char('"'); i += 2; continue; }
                    ++i; closed = true; break;
                }
                s += input[i++];
            }
            if (!closed) { if (error) *error = QStringLiteral("Unclosed string"); return {}; }
            Token t; t.type = TokType::String; t.text = s; out << t; continue;
        }
        if (c == QLatin1Char('\'')) {
            ++i; QString s; bool closed = false;
            while (i < n) {
                if (input[i] == QLatin1Char('\'')) {
                    if (i + 1 < n && input[i + 1] == QLatin1Char('\'')) { s += QLatin1Char('\''); i += 2; continue; }
                    ++i; closed = true; break;
                }
                s += input[i++];
            }
            if (!closed) { if (error) *error = QStringLiteral("Unclosed sheet name"); return {}; }
            Token t; t.type = TokType::Ident; t.text = s; out << t;
            Token b; b.type = TokType::Bang; b.text = QStringLiteral("!"); out << b;
            continue;
        }
        if (c.isLetter() || c == QLatin1Char('_') || c == QLatin1Char('$') || c == QLatin1Char('#')) {
            int start = i;
            while (i < n && (input[i].isLetterOrNumber() || input[i] == QLatin1Char('_')
                             || input[i] == QLatin1Char('.') || input[i] == QLatin1Char('$')
                             || input[i] == QLatin1Char('#') || input[i] == QLatin1Char('?'))) ++i;
            Token t; t.type = TokType::Ident; t.text = input.mid(start, i - start); out << t; continue;
        }
        if (c == QLatin1Char('(')) { out << Token{TokType::LParen, QStringLiteral("("), 0}; ++i; continue; }
        if (c == QLatin1Char(')')) { out << Token{TokType::RParen, QStringLiteral(")"), 0}; ++i; continue; }
        if (c == QLatin1Char(',')) { out << Token{TokType::Comma, QStringLiteral(","), 0}; ++i; continue; }
        if (c == QLatin1Char(':')) { out << Token{TokType::Colon, QStringLiteral(":"), 0}; ++i; continue; }
        if (c == QLatin1Char('%')) { out << Token{TokType::Percent, QStringLiteral("%"), 0}; ++i; continue; }
        if (c == QLatin1Char('!')) { out << Token{TokType::Bang, QStringLiteral("!"), 0}; ++i; continue; }
        if (c == QLatin1Char('=') || c == QLatin1Char('<') || c == QLatin1Char('>')) {
            QString op(1, c);
            if (i + 1 < n && (input[i + 1] == QLatin1Char('=') || (c == QLatin1Char('<') && input[i + 1] == QLatin1Char('>'))))
                op += input[++i];
            out << Token{TokType::Op, op, 0}; ++i; continue;
        }
        if (c == QLatin1Char('+') || c == QLatin1Char('-') || c == QLatin1Char('*') || c == QLatin1Char('/')
            || c == QLatin1Char('^') || c == QLatin1Char('&')) {
            out << Token{TokType::Op, QString(c), 0}; ++i; continue;
        }
        if (c == QLatin1Char('[') || c == QLatin1Char(']') || c == QLatin1Char('@') || c == QLatin1Char('{') || c == QLatin1Char('}')) {
            if (unsupported) *unsupported = true;
            if (error) *error = QStringLiteral("Unsupported formula syntax");
            return {};
        }
        if (error) *error = QStringLiteral("Unexpected character");
        if (unsupported) *unsupported = true;
        return {};
    }
    out << Token{TokType::End, QString(), 0};
    return out;
}

} // namespace flux::formula
