#include "formula/parser.h"
#include "formula/eval.h"
#include <QRegularExpression>
#include <QChar>

namespace flux::formula {

Parser::Parser(const QVector<Token> &tokens) : m_t(tokens) {}
const Token &Parser::cur() const { return m_t[m_i < m_t.size() ? m_i : m_t.size() - 1]; }

bool Parser::accept(TokType t, const QString &op)
{
    if (m_i >= m_t.size() || cur().type != t) return false;
    if (!op.isEmpty() && cur().text != op) return false;
    ++m_i;
    return true;
}

bool isValidCellReference(const QString &text, int *row, int *col)
{
    static const QRegularExpression re(QStringLiteral("^\\$?([A-Za-z]{1,3})\\$?([0-9]{1,7})$"));
    auto m = re.match(text);
    if (!m.hasMatch()) return false;
    QString letters = m.captured(1).toUpper();
    int c = 0;
    for (QChar ch : letters) c = c * 26 + (ch.unicode() - 'A' + 1);
    bool ok = false;
    int r = m.captured(2).toInt(&ok);
    if (!ok || r < 1 || c < 1 || r > 1048576 || c > 16384) return false;
    if (row) *row = r - 1;
    if (col) *col = c - 1;
    return true;
}

std::shared_ptr<Node> Parser::makeRef(const QString &name, const QString &sheet)
{
    auto n = std::make_shared<Node>();
    n->kind = Node::Ref;
    n->sheet = sheet;
    if (!isValidCellReference(name, &n->row, &n->col)) {
        n->kind = Node::Error;
        n->text = QStringLiteral("#REF!");
    }
    return n;
}

std::shared_ptr<Node> Parser::parse(QString *error, bool *unsupported)
{
    auto n = expr(0);
    if (!n) return nullptr;
    if (cur().type != TokType::End) {
        if (error) *error = QStringLiteral("Unexpected text in formula");
        if (unsupported) *unsupported = true;
        return nullptr;
    }
    return n;
}

static int precedence(const Token &t)
{
    if (t.type == TokType::Percent) return 5;
    if (t.type != TokType::Op) return -1;
    if (t.text == QLatin1String("^")) return 4;
    if (t.text == QLatin1String("*") || t.text == QLatin1String("/")) return 3;
    if (t.text == QLatin1String("+") || t.text == QLatin1String("-")) return 2;
    if (t.text == QLatin1String("&")) return 1;
    if (t.text == QLatin1String("=") || t.text == QLatin1String("<>") || t.text == QLatin1String("<")
        || t.text == QLatin1String(">") || t.text == QLatin1String("<=") || t.text == QLatin1String(">=")) return 0;
    return -1;
}

std::shared_ptr<Node> Parser::expr(int minPrec)
{
    auto lhs = unary();
    if (!lhs) return nullptr;
    while (cur().type == TokType::Percent) {
        ++m_i;
        auto n = std::make_shared<Node>(); n->kind = Node::Binary; n->text = QStringLiteral("%");
        n->args << lhs; lhs = n;
    }
    while (true) {
        int prec = precedence(cur());
        if (prec < minPrec) break;
        QString op = cur().text;
        ++m_i;
        bool rightAssoc = (op == QLatin1String("^"));
        auto rhs = expr(prec + (rightAssoc ? 0 : 1));
        if (!rhs) return nullptr;
        auto n = std::make_shared<Node>(); n->kind = Node::Binary; n->text = op;
        n->args << lhs << rhs; lhs = n;
    }
    return lhs;
}

std::shared_ptr<Node> Parser::unary()
{
    if (cur().type == TokType::Op && (cur().text == QLatin1String("+") || cur().text == QLatin1String("-"))) {
        QString op = cur().text; ++m_i;
        auto v = unary();
        if (!v) return nullptr;
        auto n = std::make_shared<Node>(); n->kind = Node::Unary; n->text = op; n->args << v; return n;
    }
    return primary();
}

std::shared_ptr<Node> Parser::primary()
{
    const Token t = cur();
    if (t.type == TokType::Number) {
        ++m_i; auto n = std::make_shared<Node>(); n->kind = Node::Number; n->number = t.number; return n;
    }
    if (t.type == TokType::String) {
        ++m_i; auto n = std::make_shared<Node>(); n->kind = Node::Text; n->text = t.text; return n;
    }
    if (t.type == TokType::LParen) {
        ++m_i; auto n = expr(0); if (!accept(TokType::RParen)) return nullptr; return n;
    }
    if (t.type == TokType::Ident) {
        QString id = t.text; ++m_i;
        if (id.startsWith(QLatin1Char('#'))) {
            auto n = std::make_shared<Node>(); n->kind = Node::Error; n->text = id; return n;
        }
        QString upper = id.toUpper();
        if (upper == QLatin1String("TRUE") || upper == QLatin1String("FALSE")) {
            auto n = std::make_shared<Node>(); n->kind = Node::Bool; n->boolean = (upper == QLatin1String("TRUE")); return n;
        }
        if (cur().type == TokType::LParen) {
            ++m_i;
            auto n = std::make_shared<Node>(); n->kind = Node::Func; n->text = upper;
            if (cur().type != TokType::RParen) {
                while (true) {
                    auto a = expr(0);
                    if (!a) return nullptr;
                    n->args << a;
                    if (!accept(TokType::Comma)) break;
                }
            }
            if (!accept(TokType::RParen)) return nullptr;
            // Excel users often type _xlfn.XLOOKUP; accept the prefix.
            if (n->text.startsWith(QLatin1String("_XLFN."))) n->text = n->text.mid(6);
            return n;
        }
        QString sheet;
        if (cur().type == TokType::Bang) {
            ++m_i; sheet = id;
            if (cur().type != TokType::Ident) return nullptr;
            id = cur().text; ++m_i;
        }
        auto ref = makeRef(id, sheet);
        if (cur().type == TokType::Colon) {
            ++m_i;
            if (cur().type != TokType::Ident) return nullptr;
            QString id2 = cur().text; ++m_i;
            auto r2 = makeRef(id2, sheet);
            auto n = std::make_shared<Node>(); n->kind = Node::Range;
            n->sheet = sheet; n->row = ref->row; n->col = ref->col;
            n->row2 = r2->row; n->col2 = r2->col;
            if (ref->kind == Node::Error || r2->kind == Node::Error) { n->kind = Node::Error; n->text = QStringLiteral("#REF!"); }
            return n;
        }
        return ref;
    }
    return nullptr;
}

} // namespace flux::formula
