#!/usr/bin/env python3
"""Merge the parts of OPNsense's config.xml that this repo manages into a full config.

    merge_config.py BASE MANAGED OUT     -> prints "changed" if OUT differs from BASE

MANAGED is a partial <opnsense> document. Its elements are walked alongside BASE:
  ansible="replace"  the element replaces BASE's (created if missing)
  ansible="delete"   BASE's element is removed
  ansible="items"    a list (rules, hosts, ...): BASE items whose uuid isn't in MANAGED are
                     removed, the others are merged like below
  (no attribute)     descend into it, creating it in BASE if missing; a leaf sets the text
Repeated elements are matched by their uuid attribute, else by their <name> child. Fields
OPNsense fills in itself (defaults, see resave_models.php) are kept.
Everything else in BASE (certificates, plugin defaults, revisions) is kept, so the
firewall's own additions survive a deploy.
"""
import copy
import shutil
import sys
import time
import xml.etree.ElementTree as ET


def find(parent, el):
    if el.get("uuid"):
        return next((c for c in parent.findall(el.tag) if c.get("uuid") == el.get("uuid")), None)
    name = el.findtext("name")
    for child in parent.findall(el.tag):
        if name is None or child.findtext("name") == name:
            return child
    return None


def merge(base, managed):
    for el in managed:
        mode = el.attrib.pop("ansible", None)
        cur = find(base, el)
        if mode == "delete":
            if cur is not None:
                base.remove(cur)
        elif mode == "replace":
            new = copy.deepcopy(el)
            if cur is None:
                base.append(new)
            else:
                base[list(base).index(cur)] = new
        else:
            if cur is None:
                cur = ET.SubElement(base, el.tag, el.attrib)
            if mode == "items":
                keep = {c.get("uuid") for c in el}
                for c in list(cur):
                    if c.get("uuid") not in keep:
                        cur.remove(c)
            if len(el) == 0:
                cur.text = el.text
            merge(cur, el)


def main(base_path, managed_path, out_path):
    tree = ET.parse(base_path)
    ET.indent(tree, "  ")
    before = ET.tostring(tree.getroot())
    merge(tree.getroot(), ET.parse(managed_path).getroot())
    ET.indent(tree, "  ")
    changed = ET.tostring(tree.getroot()) != before
    if changed and base_path == out_path == "/conf/config.xml":
        # same naming as OPNsense's own backups, so it shows up in System > Configuration > History
        shutil.copy(base_path, f"/conf/backup/config-{time.time():.4f}.xml")
    if changed or base_path != out_path:
        tree.write(out_path, encoding="unicode", xml_declaration=True)
    if changed:
        print("changed")


if __name__ == "__main__":
    main(*sys.argv[1:4])
