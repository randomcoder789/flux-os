#pragma once
#include <QString>
#include <QStringList>
#include <QVector>

namespace flux::red {

struct Tool {
    QString id;
    QString name;
    QString summary;
    QString category;
    QString binary;
    QStringList argTemplate;
    bool risky = false;
    bool needsRoot = false;
    bool needsNet = false;
    bool ownWindow = false;
    bool optional = false;
    QString targetLabel;
    QString optionsLabel;
};

const QVector<Tool> &catalog();
QStringList buildArgs(const Tool &tool, const QString &target, const QString &options);
QString sandboxMode(const Tool &tool, bool fakeNetwork);

} // namespace flux::red
