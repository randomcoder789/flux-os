#include "catalog.h"
#include "store.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTextStream>
#include <QFileDevice>

using namespace flux::red;

static int failures = 0;
static void check(bool cond, const QString &name)
{
    if (cond) QTextStream(stdout) << "PASS  " << name << "\n";
    else { QTextStream(stderr) << "FAIL  " << name << "\n"; ++failures; }
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    const auto &tools = catalog();
    check(tools.size() >= 25, QStringLiteral("tool catalog has 25 or more tools"));
    bool hasGhidra = false, hasKeyRisky = false;
    for (const Tool &t : tools) {
        if (t.id == QStringLiteral("ghidra") && t.optional) hasGhidra = true;
        if (t.id == QStringLiteral("responder") && t.risky) hasKeyRisky = true;
    }
    check(hasGhidra, QStringLiteral("Ghidra is optional"));
    check(hasKeyRisky, QStringLiteral("risky tools are marked"));
    const struct { const char *id; const char *binary; } expectedCommands[] = {
        {"ffuf", "ffuf"}, {"subfinder", "subfinder"}, {"responder", "responder"},
        {"hashid", "hashid"}, {"crunch", "crunch"}, {"harvester", "theHarvester"},
        {"dnsrecon", "dnsrecon"}, {"cewl", "cewl"},
    };
    for (const auto &expected : expectedCommands) {
        bool found = false;
        for (const Tool &t : tools) {
            if (t.id == QLatin1String(expected.id) && t.binary == QLatin1String(expected.binary)) found = true;
        }
        check(found, QStringLiteral("%1 calls %2").arg(QLatin1String(expected.id), QLatin1String(expected.binary)));
    }
    check(sandboxMode(tools.first(), false) == QStringLiteral("net"), QStringLiteral("network tools use network sandbox"));

    const Tool *hashid = nullptr;
    const Tool *mitm = nullptr;
    const Tool *msf = nullptr;
    const Tool *tshark = nullptr;
    const Tool *hydra = nullptr;
    for (const Tool &t : tools) {
        if (t.id == QStringLiteral("hashid")) hashid = &t;
        if (t.id == QStringLiteral("mitmproxy")) mitm = &t;
        if (t.id == QStringLiteral("msf")) msf = &t;
        if (t.id == QStringLiteral("tshark")) tshark = &t;
        if (t.id == QStringLiteral("hydra")) hydra = &t;
    }
    check(hashid && buildArgs(*hashid, QStringLiteral("5f4dcc3b5aa765d61d8327deb882cf99"), QString()).contains(QStringLiteral("5f4dcc3b5aa765d61d8327deb882cf99")), QStringLiteral("hashid passes the hash argument"));
    check(mitm && sandboxMode(*mitm, false) == QStringLiteral("net"), QStringLiteral("mitmproxy can use the network"));
    check(msf && sandboxMode(*msf, false) == QStringLiteral("net"), QStringLiteral("metasploit console can use the network"));
    check(tshark && sandboxMode(*tshark, false) == QStringLiteral("root"), QStringLiteral("tshark runs as a privileged capture tool"));
    if (hydra) {
        const QStringList ha = buildArgs(*hydra, QStringLiteral("127.0.0.1"), QStringLiteral("-l lab -P /tmp/list.txt -s 12222"));
        check(ha.contains(QStringLiteral("-l")) && ha.contains(QStringLiteral("lab")) && ha.contains(QStringLiteral("12222")) && ha.last() == QStringLiteral("ssh"), QStringLiteral("hydra builds flags, target and service"));
    }

    const Tool *nmap = nullptr;
    for (const Tool &t : tools) if (t.id == QStringLiteral("nmap")) nmap = &t;
    check(nmap != nullptr, QStringLiteral("nmap exists"));
    if (nmap) {
        const QStringList a = buildArgs(*nmap, QStringLiteral("192.168.1.10"), QString());
        check(a.contains(QStringLiteral("192.168.1.10")) && a.first() == QStringLiteral("-sV"), QStringLiteral("nmap arguments are built"));
    }

    QTemporaryDir dir;
    check(dir.isValid(), QStringLiteral("temp dir for store"));
    Store store(dir.filePath(QStringLiteral("red.db")));
    check(store.isOpen(), QStringLiteral("SQLite store opens"));
    const qint64 run = store.startRun(QStringLiteral("nmap"), QStringLiteral("nmap -sV localhost"));
    store.appendOutput(run, QStringLiteral("output\n"));
    store.finishRun(run, 0, QStringLiteral("done"));
    auto runs = store.recentRuns();
    check(runs.size() == 1 && runs.first().status == QStringLiteral("done"), QStringLiteral("run log saves runs"));
    const qint64 f = store.addFinding(QStringLiteral("Open test port"), QStringLiteral("Low"), QStringLiteral("127.0.0.1"), QStringLiteral("output"), QStringLiteral("fix"));
    check(f > 0 && store.findings().size() == 1, QStringLiteral("findings save"));
    const qint64 s = store.addScope(QStringLiteral("Lab"), QStringLiteral("127.0.0.1"), QStringLiteral("only lab"), QString(), true);
    check(s > 0 && store.scopeAllows(QStringLiteral("127.0.0.1:8080")), QStringLiteral("scope allows in-scope target"));
    store.addScope(QStringLiteral("Other"), QStringLiteral("example.com"), QStringLiteral("not ours"), QString(), false);
    check(!store.scopeAllows(QStringLiteral("example.com")), QStringLiteral("scope blocks out-of-scope target"));
    store.audit(QStringLiteral("matt"), QStringLiteral("launch"), QStringLiteral("nmap"));
    check(store.auditTail().size() == 1, QStringLiteral("audit line is saved"));
    check(QFile::permissions(store.path()).testFlag(QFileDevice::WriteOwner), QStringLiteral("database is private to owner"));

    return failures == 0 ? 0 : 1;
}
