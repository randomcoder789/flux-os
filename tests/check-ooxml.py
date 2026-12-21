#!/usr/bin/env python3
"""Build tiny valid OOXML files and check their ZIP/XML structure.

This checks the fixtures and our expected package shape. It does not run the
C++ Flux Office reader or writer; those are tested by ctest on Linux.
"""
from __future__ import annotations

import io
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

REL = "http://schemas.openxmlformats.org/package/2006/relationships"
CT = "http://schemas.openxmlformats.org/package/2006/content-types"
W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
S = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
P = "http://schemas.openxmlformats.org/presentationml/2006/main"
A = "http://schemas.openxmlformats.org/drawingml/2006/main"
R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def rels(items):
    root = ET.Element(f"{{{REL}}}Relationships")
    for rid, typ, target in items:
        ET.SubElement(root, f"{{{REL}}}Relationship", Id=rid, Type=typ, Target=target)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def content_types(overrides):
    root = ET.Element(f"{{{CT}}}Types")
    ET.SubElement(root, f"{{{CT}}}Default", Extension="rels", ContentType="application/vnd.openxmlformats-package.relationships+xml")
    ET.SubElement(root, f"{{{CT}}}Default", Extension="xml", ContentType="application/xml")
    for part, ctype in overrides.items():
        ET.SubElement(root, f"{{{CT}}}Override", PartName=part, ContentType=ctype)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def write_zip(path: Path, parts: dict[str, bytes]):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in parts.items():
            z.writestr(name, data)
    return path


def make_docx(path: Path):
    doc = ET.Element(f"{{{W}}}document")
    body = ET.SubElement(doc, f"{{{W}}}body")
    p = ET.SubElement(body, f"{{{W}}}p")
    r = ET.SubElement(p, f"{{{W}}}r")
    t = ET.SubElement(r, f"{{{W}}}t")
    t.text = "Hello Flux Office"
    return write_zip(path, {
        "[Content_Types].xml": content_types({"/word/document.xml": "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"}),
        "_rels/.rels": rels([("rId1", f"{R}/officeDocument", "word/document.xml")]),
        "word/document.xml": ET.tostring(doc, encoding="utf-8", xml_declaration=True),
    })


def make_xlsx(path: Path):
    wb = ET.Element(f"{{{S}}}workbook")
    sheets = ET.SubElement(wb, f"{{{S}}}sheets")
    sh = ET.SubElement(sheets, f"{{{S}}}sheet", name="Sheet1", sheetId="1")
    sh.set(f"{{{R}}}id", "rId1")
    ws = ET.Element(f"{{{S}}}worksheet")
    data = ET.SubElement(ws, f"{{{S}}}sheetData")
    row = ET.SubElement(data, f"{{{S}}}row", r="1")
    c1 = ET.SubElement(row, f"{{{S}}}c", r="A1")
    ET.SubElement(c1, f"{{{S}}}v").text = "2"
    c2 = ET.SubElement(row, f"{{{S}}}c", r="B1")
    ET.SubElement(c2, f"{{{S}}}f").text = "SUM(A1:A1)"
    ET.SubElement(c2, f"{{{S}}}v").text = "2"
    return write_zip(path, {
        "[Content_Types].xml": content_types({
            "/xl/workbook.xml": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
            "/xl/worksheets/sheet1.xml": "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml",
        }),
        "_rels/.rels": rels([("rId1", f"{R}/officeDocument", "xl/workbook.xml")]),
        "xl/workbook.xml": ET.tostring(wb, encoding="utf-8", xml_declaration=True),
        "xl/_rels/workbook.xml.rels": rels([("rId1", f"{R}/worksheet", "worksheets/sheet1.xml")]),
        "xl/worksheets/sheet1.xml": ET.tostring(ws, encoding="utf-8", xml_declaration=True),
    })


def make_pptx(path: Path):
    pres = ET.Element(f"{{{P}}}presentation")
    lst = ET.SubElement(pres, f"{{{P}}}sldIdLst")
    sid = ET.SubElement(lst, f"{{{P}}}sldId", id="256")
    sid.set(f"{{{R}}}id", "rId1")
    ET.SubElement(pres, f"{{{P}}}sldSz", cx="12192000", cy="6858000")
    sld = ET.Element(f"{{{P}}}sld")
    csld = ET.SubElement(sld, f"{{{P}}}cSld")
    tree = ET.SubElement(csld, f"{{{P}}}spTree")
    sp = ET.SubElement(tree, f"{{{P}}}sp")
    spPr = ET.SubElement(sp, f"{{{P}}}spPr")
    xfrm = ET.SubElement(spPr, f"{{{A}}}xfrm")
    ET.SubElement(xfrm, f"{{{A}}}off", x="914400", y="914400")
    ET.SubElement(xfrm, f"{{{A}}}ext", cx="6096000", cy="914400")
    tx = ET.SubElement(sp, f"{{{P}}}txBody")
    p = ET.SubElement(tx, f"{{{P}}}p")
    r = ET.SubElement(p, f"{{{A}}}r")
    ET.SubElement(r, f"{{{A}}}t").text = "Hello slide"
    return write_zip(path, {
        "[Content_Types].xml": content_types({
            "/ppt/presentation.xml": "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml",
            "/ppt/slides/slide1.xml": "application/vnd.openxmlformats-officedocument.presentationml.slide+xml",
        }),
        "_rels/.rels": rels([("rId1", f"{R}/officeDocument", "ppt/presentation.xml")]),
        "ppt/presentation.xml": ET.tostring(pres, encoding="utf-8", xml_declaration=True),
        "ppt/_rels/presentation.xml.rels": rels([("rId1", f"{R}/slide", "slides/slide1.xml")]),
        "ppt/slides/slide1.xml": ET.tostring(sld, encoding="utf-8", xml_declaration=True),
    })


def check(path: Path, main: str, main_ctype: str, required: list[str]):
    bad = []
    with zipfile.ZipFile(path) as z:
        names = set(z.namelist())
        if "[Content_Types].xml" not in names:
            bad.append("missing [Content_Types].xml")
        else:
            ct = ET.fromstring(z.read("[Content_Types].xml"))
            found = {e.get("PartName"): e.get("ContentType") for e in ct.findall(f"{{{CT}}}Override")}
            if found.get("/" + main) != main_ctype:
                bad.append(f"main content type mismatch for {main}: {found.get('/' + main)!r}")
        if "_rels/.rels" not in names:
            bad.append("missing _rels/.rels")
        else:
            root = ET.fromstring(z.read("_rels/.rels"))
            targets = {e.get("Target") for e in root.findall(f"{{{REL}}}Relationship")}
            if main not in targets:
                bad.append("main part is not linked from _rels/.rels")
        for part in required:
            if part not in names:
                bad.append(f"missing part {part}")
            else:
                try:
                    ET.fromstring(z.read(part))
                except ET.ParseError as exc:
                    bad.append(f"bad XML in {part}: {exc}")
    return bad


def main() -> int:
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/ooxml-fixtures")
    out.mkdir(parents=True, exist_ok=True)
    checks = [
        (make_docx(out / "fixture.docx"), "word/document.xml",
         "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml", ["word/document.xml"]),
        (make_xlsx(out / "fixture.xlsx"), "xl/workbook.xml",
         "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml", ["xl/workbook.xml", "xl/worksheets/sheet1.xml"]),
        (make_pptx(out / "fixture.pptx"), "ppt/presentation.xml",
         "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml", ["ppt/presentation.xml", "ppt/slides/slide1.xml"]),
    ]
    failed = False
    for path, main_part, ctype, required in checks:
        problems = check(path, main_part, ctype, required)
        if problems:
            failed = True
            for p in problems:
                print(f"FAIL  OOXML fixture {path.name}: {p}", file=sys.stderr)
        else:
            print(f"PASS  OOXML fixture: {path.name} ({path.stat().st_size} bytes)")
    # A corrupt file must be rejected by the zip reader without touching its bytes.
    corrupt = out / "corrupt.docx"
    corrupt.write_bytes(b"not a zip file")
    if zipfile.is_zipfile(corrupt):
        print("FAIL  corrupt fixture was accepted", file=sys.stderr)
        failed = True
    else:
        print("PASS  OOXML fixture: corrupt file rejected")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
