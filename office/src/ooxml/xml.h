#pragma once
#include <QByteArray>
#include <QString>
#include <QStringList>
#include <QList>
#include <libxml/tree.h>

namespace flux::xml {

xmlDocPtr parse(const QByteArray &bytes, QString *error = nullptr, bool *hasDtd = nullptr);
QByteArray serialize(xmlDocPtr doc);
xmlNodePtr child(xmlNodePtr parent, const char *name);
QList<xmlNodePtr> children(xmlNodePtr parent, const char *name);
QString attr(xmlNodePtr node, const char *name);
QString attrNS(xmlNodePtr node, const char *nsUri, const char *localName);
QString text(xmlNodePtr node);
void setAttr(xmlNodePtr node, const char *name, const QString &value);
xmlNodePtr addChild(xmlNodePtr parent, const char *name, const QString &value = QString());
// Create a child element in the given namespace. The namespace prefix is
// looked up by URI in scope; if it is missing, it is declared on the child.
xmlNodePtr addChildNS(xmlNodePtr parent, const char *nsUri, const char *name, const QString &value = QString());
xmlDocPtr newDocRoot(const char *rootName, const char *nsUri, const char *prefix = nullptr);
xmlDocPtr newDoc(const char *rootName, const char *nsUri, const char *prefix = nullptr);
xmlNodePtr addRoot(xmlDocPtr doc, const char *name, const char *nsUri, const char *prefix = nullptr);
QString relsPath(const QString &part);
QString resolveTarget(const QString &part, const QString &target);
QStringList nodeNames(xmlNodePtr parent);
bool hasAnyChildOtherThan(xmlNodePtr parent, const QStringList &allowed);
void setXmlSpacePreserve(xmlNodePtr node);
QString attrLocal(xmlNodePtr node, const char *localName);

} // namespace flux::xml
