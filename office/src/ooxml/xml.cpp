#include "ooxml/xml.h"
#include <QFileInfo>
#include <QDir>
#include <QList>
#include <cstring>

namespace flux::xml {

xmlDocPtr parse(const QByteArray &bytes, QString *error, bool *hasDtd)
{
    xmlDocPtr doc = xmlReadMemory(bytes.constData(), bytes.size(), nullptr, nullptr,
                                  XML_PARSE_NONET | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
    if (!doc) {
        if (error) *error = QStringLiteral("Invalid XML");
        return nullptr;
    }
    if (hasDtd) *hasDtd = doc->intSubset != nullptr || doc->extSubset != nullptr;
    return doc;
}

QByteArray serialize(xmlDocPtr doc)
{
    xmlChar *mem = nullptr;
    int size = 0;
    xmlDocDumpMemoryEnc(doc, &mem, &size, "UTF-8");
    QByteArray out(reinterpret_cast<const char *>(mem), size);
    if (mem) xmlFree(mem);
    return out;
}

xmlNodePtr child(xmlNodePtr parent, const char *name)
{
    if (!parent) return nullptr;
    for (xmlNodePtr n = parent->children; n; n = n->next) {
        if (n->type == XML_ELEMENT_NODE && std::strcmp(reinterpret_cast<const char *>(n->name), name) == 0)
            return n;
    }
    return nullptr;
}

QList<xmlNodePtr> children(xmlNodePtr parent, const char *name)
{
    QList<xmlNodePtr> out;
    if (!parent) return out;
    for (xmlNodePtr n = parent->children; n; n = n->next) {
        if (n->type == XML_ELEMENT_NODE && std::strcmp(reinterpret_cast<const char *>(n->name), name) == 0)
            out << n;
    }
    return out;
}

QString attr(xmlNodePtr node, const char *name)
{
    if (!node) return QString();
    xmlChar *v = xmlGetProp(node, reinterpret_cast<const xmlChar *>(name));
    if (!v) return QString();
    QString out = QString::fromUtf8(reinterpret_cast<const char *>(v));
    xmlFree(v);
    return out;
}

QString text(xmlNodePtr node)
{
    if (!node) return QString();
    xmlChar *v = xmlNodeGetContent(node);
    if (!v) return QString();
    QString out = QString::fromUtf8(reinterpret_cast<const char *>(v));
    xmlFree(v);
    return out;
}

void setAttr(xmlNodePtr node, const char *name, const QString &value)
{
    if (!node) return;
    xmlSetProp(node, reinterpret_cast<const xmlChar *>(name),
               reinterpret_cast<const xmlChar *>(value.toUtf8().constData()));
}

xmlNodePtr addChild(xmlNodePtr parent, const char *name, const QString &value)
{
    if (!parent) return nullptr;
    xmlNodePtr n = xmlNewChild(parent, nullptr, reinterpret_cast<const xmlChar *>(name), nullptr);
    if (n && !value.isEmpty()) {
        xmlNodePtr t = xmlNewText(reinterpret_cast<const xmlChar *>(value.toUtf8().constData()));
        xmlAddChild(n, t);
    }
    return n;
}

xmlNodePtr addChildNS(xmlNodePtr parent, const char *nsUri, const char *name, const QString &value)
{
    if (!parent || !nsUri) return addChild(parent, name, value);
    xmlNsPtr ns = xmlSearchNsByHref(parent->doc, parent, reinterpret_cast<const xmlChar *>(nsUri));
    if (!ns) ns = xmlNewNs(parent, reinterpret_cast<const xmlChar *>(nsUri), nullptr);
    xmlNodePtr n = xmlNewChild(parent, ns, reinterpret_cast<const xmlChar *>(name), nullptr);
    if (n && !value.isEmpty())
        xmlAddChild(n, xmlNewText(reinterpret_cast<const xmlChar *>(value.toUtf8().constData())));
    return n;
}

xmlDocPtr newDocRoot(const char *rootName, const char *nsUri, const char *prefix)
{
    xmlDocPtr doc = xmlNewDoc(reinterpret_cast<const xmlChar *>("1.0"));
    xmlNodePtr root = xmlNewNode(nullptr, reinterpret_cast<const xmlChar *>(rootName));
    xmlNsPtr ns = xmlNewNs(root, reinterpret_cast<const xmlChar *>(nsUri),
                           prefix ? reinterpret_cast<const xmlChar *>(prefix) : nullptr);
    xmlSetNs(root, ns);
    xmlDocSetRootElement(doc, root);
    return doc;
}

xmlNodePtr addRoot(xmlDocPtr doc, const char *name, const char *nsUri, const char *prefix)
{
    xmlNodePtr root = xmlNewNode(nullptr, reinterpret_cast<const xmlChar *>(name));
    xmlNsPtr ns = nullptr;
    if (nsUri) ns = xmlNewNs(root, reinterpret_cast<const xmlChar *>(nsUri),
                             prefix ? reinterpret_cast<const xmlChar *>(prefix) : nullptr);
    if (ns) xmlSetNs(root, ns);
    xmlDocSetRootElement(doc, root);
    return root;
}

xmlDocPtr newDoc(const char *rootName, const char *nsUri, const char *prefix)
{
    xmlDocPtr doc = xmlNewDoc(reinterpret_cast<const xmlChar *>("1.0"));
    addRoot(doc, rootName, nsUri, prefix);
    return doc;
}

QString relsPath(const QString &part)
{
    int slash = part.lastIndexOf(QLatin1Char('/'));
    if (slash < 0) return QStringLiteral("_rels/") + part + QStringLiteral(".rels");
    return part.left(slash + 1) + QStringLiteral("_rels/") + part.mid(slash + 1) + QStringLiteral(".rels");
}

QString resolveTarget(const QString &part, const QString &target)
{
    if (target.startsWith(QLatin1Char('/'))) return QDir::cleanPath(target.mid(1));
    int slash = part.lastIndexOf(QLatin1Char('/'));
    QString base = slash < 0 ? QString() : part.left(slash);
    return QDir::cleanPath(base.isEmpty() ? target : base + QLatin1Char('/') + target);
}

QStringList nodeNames(xmlNodePtr parent)
{
    QStringList out;
    if (!parent) return out;
    for (xmlNodePtr n = parent->children; n; n = n->next) {
        if (n->type == XML_ELEMENT_NODE)
            out << QString::fromUtf8(reinterpret_cast<const char *>(n->name));
    }
    return out;
}

void setXmlSpacePreserve(xmlNodePtr node)
{
    if (!node) return;
    xmlNsPtr ns = xmlSearchNsByHref(node->doc, node, reinterpret_cast<const xmlChar *>("http://www.w3.org/XML/1998/namespace"));
    if (!ns) ns = xmlNewNs(node, reinterpret_cast<const xmlChar *>("http://www.w3.org/XML/1998/namespace"), reinterpret_cast<const xmlChar *>("xml"));
    xmlSetNsProp(node, ns, reinterpret_cast<const xmlChar *>("space"), reinterpret_cast<const xmlChar *>("preserve"));
}

QString attrNS(xmlNodePtr node, const char *nsUri, const char *localName)
{
    if (!node || !nsUri || !localName) return QString();
    xmlChar *v = xmlGetNsProp(node, reinterpret_cast<const xmlChar *>(localName),
                              reinterpret_cast<const xmlChar *>(nsUri));
    if (!v) return QString();
    QString out = QString::fromUtf8(reinterpret_cast<const char *>(v));
    xmlFree(v);
    return out;
}

QString attrLocal(xmlNodePtr node, const char *localName)
{
    if (!node) return QString();
    for (xmlAttrPtr a = node->properties; a; a = a->next) {
        if (std::strcmp(reinterpret_cast<const char *>(a->name), localName) == 0) {
            xmlChar *v = xmlNodeListGetString(node->doc, a->children, 1);
            if (!v) return QString();
            QString out = QString::fromUtf8(reinterpret_cast<const char *>(v));
            xmlFree(v);
            return out;
        }
    }
    return QString();
}

bool hasAnyChildOtherThan(xmlNodePtr parent, const QStringList &allowed)
{
    for (xmlNodePtr n = parent ? parent->children : nullptr; n; n = n->next) {
        if (n->type != XML_ELEMENT_NODE) continue;
        if (!allowed.contains(QString::fromUtf8(reinterpret_cast<const char *>(n->name))))
            return true;
    }
    return false;
}

} // namespace flux::xml
