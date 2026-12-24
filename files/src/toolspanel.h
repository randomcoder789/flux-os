#pragma once
#include <QComboBox>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QString>
#include <QStringList>
#include <QVBoxLayout>
#include <QVector>
#include <QWidget>

namespace flux::tools {

struct Entry {
    QString label;
    QStringList args;
    QString hint;
};

// A real tool launcher: runs the Flux helper command and shows its output.
// No button is decorative; every entry maps to one helper subcommand.
class Panel : public QWidget {
public:
    Panel(const QString &helper, const QVector<Entry> &entries, QWidget *parent = nullptr)
        : QWidget(parent), m_helper(helper), m_entries(entries)
    {
        auto *lay = new QVBoxLayout(this);
        lay->setContentsMargins(8, 8, 8, 8);
        lay->setSpacing(6);
        m_pick = new QComboBox(this);
        for (const Entry &e : m_entries) m_pick->addItem(e.label);
        m_hint = new QLabel(this);
        m_hint->setWordWrap(true);
        m_extra = new QLineEdit(this);
        m_extra->setPlaceholderText(QStringLiteral("Extra arguments (optional)"));
        auto *row = new QHBoxLayout();
        auto *runBtn = new QPushButton(QStringLiteral("Run tool"), this);
        auto *ai = new QPushButton(QStringLiteral("Ask Flux AI"), this);
        row->addWidget(runBtn, 1);
        row->addWidget(ai, 1);
        m_out = new QPlainTextEdit(this);
        m_out->setReadOnly(true);
        lay->addWidget(m_pick);
        lay->addWidget(m_hint);
        lay->addWidget(m_extra);
        lay->addLayout(row);
        lay->addWidget(m_out, 1);

        connect(m_pick, QOverload<int>::of(&QComboBox::currentIndexChanged), this, [this](int) { showHint(); });
        connect(runBtn, &QPushButton::clicked, this, [this] { run(false); });
        connect(ai, &QPushButton::clicked, this, [this] { run(true); });
        showHint();
    }

    void setExtra(const QString &text) { m_extra->setText(text); }
    QString output() const { return m_out->toPlainText(); }

private:
    QString m_helper;
    QVector<Entry> m_entries;
    QComboBox *m_pick = nullptr;
    QLabel *m_hint = nullptr;
    QLineEdit *m_extra = nullptr;
    QPlainTextEdit *m_out = nullptr;

    void showHint()
    {
        const int i = m_pick ? m_pick->currentIndex() : -1;
        if (!m_hint) return;
        m_hint->setText(i >= 0 && i < m_entries.size() ? m_entries.at(i).hint : QString());
    }

    void run(bool askAi)
    {
        const int i = m_pick->currentIndex();
        if (i < 0 || i >= m_entries.size()) return;
        const Entry &e = m_entries.at(i);
        QStringList args = e.args;
        const QString extra = m_extra->text().trimmed();
        if (!extra.isEmpty()) args += QProcess::splitCommand(extra);
        m_out->setPlainText(QStringLiteral("$ %1 %2\n").arg(m_helper, args.join(QLatin1Char(' '))));
        if (askAi) {
            const QString prompt = QStringLiteral("Explain this Flux tool result and suggest the next step:\n%1 %2\n%3")
                                       .arg(m_helper, args.join(QLatin1Char(' ')), m_out->toPlainText());
            QProcess ai;
            ai.start(QStringLiteral("/usr/local/bin/flux-ai-pick"), {QStringLiteral("ask"), prompt});
            ai.waitForFinished(60000);
            m_out->appendPlainText(QString::fromUtf8(ai.readAllStandardOutput()));
            if (m_out->toPlainText().trimmed().isEmpty()) m_out->appendPlainText(QString::fromUtf8(ai.readAllStandardError()));
            return;
        }
        QProcess p;
        p.start(m_helper, args);
        if (!p.waitForStarted(5000)) {
            m_out->appendPlainText(QStringLiteral("Could not start %1").arg(m_helper));
            return;
        }
        p.waitForFinished(120000);
        m_out->appendPlainText(QString::fromUtf8(p.readAllStandardOutput()));
        const QString err = QString::fromUtf8(p.readAllStandardError());
        if (!err.isEmpty()) m_out->appendPlainText(err);
        m_out->appendPlainText(QStringLiteral("[exit %1]").arg(p.exitCode()));
    }
};

} // namespace flux::tools
