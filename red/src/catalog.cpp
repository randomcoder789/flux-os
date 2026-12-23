#include "catalog.h"

#include <QProcess>

namespace flux::red {

const QVector<Tool> &catalog()
{
    static const QVector<Tool> tools = {
        {QStringLiteral("nmap"), QStringLiteral("Nmap scan"), QStringLiteral("Ports and service versions on an owned host."), QStringLiteral("Scan"), QStringLiteral("nmap"), {QStringLiteral("-sV"), QStringLiteral("-T3"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Host or subnet"), QString()},
        {QStringLiteral("zap"), QStringLiteral("ZAP web scan"), QStringLiteral("OWASP ZAP quick scan in console mode."), QStringLiteral("Web"), QStringLiteral("zaproxy"), {QStringLiteral("-cmd"), QStringLiteral("-quickurl"), QStringLiteral("{target}"), QStringLiteral("-quickprogress")}, false, false, true, false, false, QStringLiteral("URL"), QString()},
        {QStringLiteral("sqlmap"), QStringLiteral("sqlmap"), QStringLiteral("Test an owned URL for SQL injection."), QStringLiteral("Web"), QStringLiteral("sqlmap"), {QStringLiteral("-u"), QStringLiteral("{target}"), QStringLiteral("--batch")}, false, false, true, false, false, QStringLiteral("URL with parameters"), QString()},
        {QStringLiteral("ffuf"), QStringLiteral("ffuf"), QStringLiteral("Find paths and virtual hosts with a wordlist."), QStringLiteral("Web"), QStringLiteral("ffuf"), {QStringLiteral("-u"), QStringLiteral("{target}"), QStringLiteral("-w"), QStringLiteral("{options}")}, false, false, true, false, false, QStringLiteral("URL with FUZZ"), QStringLiteral("Wordlist path")},
        {QStringLiteral("gobuster"), QStringLiteral("Gobuster"), QStringLiteral("Directory and DNS brute force."), QStringLiteral("Web"), QStringLiteral("gobuster"), {QStringLiteral("dir"), QStringLiteral("-u"), QStringLiteral("{target}"), QStringLiteral("-w"), QStringLiteral("{options}")}, false, false, true, false, false, QStringLiteral("URL"), QStringLiteral("Wordlist path")},
        {QStringLiteral("nikto"), QStringLiteral("Nikto"), QStringLiteral("Web server misconfiguration scan."), QStringLiteral("Web"), QStringLiteral("nikto"), {QStringLiteral("-h"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Host or URL"), QString()},
        {QStringLiteral("hashcat"), QStringLiteral("Hashcat"), QStringLiteral("Crack hashes for which Matt owns the password."), QStringLiteral("Passwords"), QStringLiteral("hashcat"), {QStringLiteral("-a"), QStringLiteral("0"), QStringLiteral("-m"), QStringLiteral("0"), QStringLiteral("{options}"), QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("Hash file"), QStringLiteral("Hash file and wordlist arguments")},
        {QStringLiteral("john"), QStringLiteral("John the Ripper"), QStringLiteral("Crack hash files Matt owns."), QStringLiteral("Passwords"), QStringLiteral("john"), {QStringLiteral("--wordlist={options}"), QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("Hash file"), QStringLiteral("Wordlist path")},
        {QStringLiteral("hydra"), QStringLiteral("Hydra"), QStringLiteral("Password test against an owned login service."), QStringLiteral("Passwords"), QStringLiteral("hydra"), {QStringLiteral("{options}"), QStringLiteral("{target}"), QStringLiteral("ssh")}, true, false, true, false, false, QStringLiteral("Host"), QStringLiteral("Flags and wordlist, for example -l lab -P /path/list.txt -s 12222")},
        {QStringLiteral("hashid"), QStringLiteral("Hash identifier"), QStringLiteral("Identify a hash type."), QStringLiteral("Passwords"), QStringLiteral("hashid"), {QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("Hash to identify"), QString()},
        {QStringLiteral("crunch"), QStringLiteral("Crunch"), QStringLiteral("Generate a wordlist from a pattern."), QStringLiteral("Passwords"), QStringLiteral("crunch"), {QStringLiteral("4"), QStringLiteral("4"), QStringLiteral("-t"), QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("Pattern, for example Pass@@"), QString()},
        {QStringLiteral("cewl"), QStringLiteral("CeWL"), QStringLiteral("Build a wordlist from an owned web page."), QStringLiteral("Passwords"), QStringLiteral("cewl"), {QStringLiteral("{target}"), QStringLiteral("-d"), QStringLiteral("2")}, false, false, true, false, false, QStringLiteral("URL"), QString()},
        {QStringLiteral("aircrack"), QStringLiteral("Aircrack-ng"), QStringLiteral("Audit Matt's own Wi-Fi capture file."), QStringLiteral("Wireless"), QStringLiteral("aircrack-ng"), {QStringLiteral("-w"), QStringLiteral("{options}"), QStringLiteral("{target}")}, true, false, false, false, false, QStringLiteral("Capture file"), QStringLiteral("Wordlist path")},
        {QStringLiteral("wifite"), QStringLiteral("Wifite"), QStringLiteral("Audit Matt's own router. Monitor mode can drop Wi-Fi."), QStringLiteral("Wireless"), QStringLiteral("wifite"), {QStringLiteral("{options}")}, true, true, true, false, false, QString(), QStringLiteral("Extra arguments, optional")},
        {QStringLiteral("tshark"), QStringLiteral("tshark capture"), QStringLiteral("Capture packets on an owned interface."), QStringLiteral("Capture"), QStringLiteral("tshark"), {QStringLiteral("-i"), QStringLiteral("{target}"), QStringLiteral("-c"), QStringLiteral("50")}, false, true, true, false, false, QStringLiteral("Interface, for example wlan0"), QString()},
        {QStringLiteral("tcpdump"), QStringLiteral("tcpdump"), QStringLiteral("Capture 20 packets on an owned interface."), QStringLiteral("Capture"), QStringLiteral("tcpdump"), {QStringLiteral("-i"), QStringLiteral("{target}"), QStringLiteral("-c"), QStringLiteral("20")}, true, true, false, false, false, QStringLiteral("Interface"), QString()},
        {QStringLiteral("msf"), QStringLiteral("Metasploit console"), QStringLiteral("Interactive Metasploit console for owned systems."), QStringLiteral("Exploit"), QStringLiteral("msfconsole"), {QStringLiteral("-q")}, true, false, true, false, false, QString(), QString()},
        {QStringLiteral("searchsploit"), QStringLiteral("SearchSploit"), QStringLiteral("Search the local ExploitDB copy."), QStringLiteral("Exploit"), QStringLiteral("searchsploit"), {QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("Product or CVE"), QString()},
        {QStringLiteral("harvester"), QStringLiteral("theHarvester"), QStringLiteral("Public information on an owned domain."), QStringLiteral("Recon"), QStringLiteral("theHarvester"), {QStringLiteral("-d"), QStringLiteral("{target}"), QStringLiteral("-b"), QStringLiteral("all"), QStringLiteral("-l"), QStringLiteral("100")}, false, false, true, false, false, QStringLiteral("Domain"), QString()},
        {QStringLiteral("dnsrecon"), QStringLiteral("dnsrecon"), QStringLiteral("DNS records for an owned domain."), QStringLiteral("Recon"), QStringLiteral("dnsrecon"), {QStringLiteral("-d"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Domain"), QString()},
        {QStringLiteral("subfinder"), QStringLiteral("subfinder"), QStringLiteral("Passive subdomains for an owned domain."), QStringLiteral("Recon"), QStringLiteral("subfinder"), {QStringLiteral("-d"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Domain"), QString()},
        {QStringLiteral("mitmproxy"), QStringLiteral("mitmproxy"), QStringLiteral("Interactive proxy for an owned app or lab target."), QStringLiteral("Intercept"), QStringLiteral("mitmproxy"), {QStringLiteral("-p"), QStringLiteral("8080")}, false, false, true, false, false, QString(), QString()},
        {QStringLiteral("bettercap"), QStringLiteral("bettercap"), QStringLiteral("Network review on an owned network. Can disrupt traffic."), QStringLiteral("Intercept"), QStringLiteral("bettercap"), {QStringLiteral("-iface"), QStringLiteral("{target}")}, true, true, false, false, false, QStringLiteral("Interface"), QString()},
        {QStringLiteral("responder"), QStringLiteral("Responder"), QStringLiteral("LLMNR, NBT-NS and mDNS test on your own network."), QStringLiteral("Intercept"), QStringLiteral("responder"), {QStringLiteral("-I"), QStringLiteral("{target}")}, true, true, false, false, false, QStringLiteral("Interface"), QString()},
        {QStringLiteral("netcat"), QStringLiteral("Netcat"), QStringLiteral("Connect to an owned host and port."), QStringLiteral("Network"), QStringLiteral("nc"), {QStringLiteral("-nv"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Host and port"), QString()},
        {QStringLiteral("socat"), QStringLiteral("socat"), QStringLiteral("Relay between two owned endpoints."), QStringLiteral("Network"), QStringLiteral("socat"), {QStringLiteral("-"), QStringLiteral("{target}")}, false, false, true, false, false, QStringLiteral("Second endpoint"), QString()},
        {QStringLiteral("binwalk"), QStringLiteral("binwalk"), QStringLiteral("Inspect firmware or binary files Matt owns."), QStringLiteral("Forensics"), QStringLiteral("binwalk"), {QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("File path"), QString()},
        {QStringLiteral("r2"), QStringLiteral("radare2"), QStringLiteral("Inspect a binary Matt owns."), QStringLiteral("Forensics"), QStringLiteral("radare2"), {QStringLiteral("{target}")}, false, false, false, false, false, QStringLiteral("File path"), QString()},
        {QStringLiteral("ghidra"), QStringLiteral("Ghidra (optional)"), QStringLiteral("Java reverse-engineering GUI. Opens its own window."), QStringLiteral("Forensics"), QStringLiteral("ghidraRun"), {}, false, false, false, true, true, QString(), QString()},
    };
    return tools;
}

QStringList buildArgs(const Tool &tool, const QString &target, const QString &options)
{
    QStringList out;
    for (const QString &token : tool.argTemplate) {
        if (token == QStringLiteral("{target}")) {
            if (!target.isEmpty()) out << target;
        } else if (token == QStringLiteral("{options}")) {
            out << QProcess::splitCommand(options);
        } else {
            out << token;
        }
    }
    return out;
}

QString sandboxMode(const Tool &tool, bool fakeNetwork)
{
    if (tool.ownWindow) return QStringLiteral("gui");
    if (tool.needsRoot) return QStringLiteral("root");
    if (fakeNetwork) return QStringLiteral("netns");
    return tool.needsNet ? QStringLiteral("net") : QStringLiteral("nonet");
}

} // namespace flux::red
