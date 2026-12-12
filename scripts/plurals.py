#!/usr/bin/env python3
"""Adds English plural variations to count strings in the String Catalog.

Keys such as "%lld keys" get a "one" form ("%lld key") so the UI never says "1 keys".
Russian plural forms are added with the Russian localization (Stage 9).
"""
import json
import re
import sys

NOUNS = {
    "keys": "key", "items": "item", "lines": "line", "errors": "error", "matches": "match",
    "nodes": "node", "paths": "path", "characters": "character", "objects": "object",
    "arrays": "array", "strings": "string", "numbers": "number", "booleans": "boolean",
    "elements": "element", "attributes": "attribute", "headings": "heading", "fixes": "fix",
    "files": "file", "results": "result", "links": "link", "images": "image", "words": "word",
    "minutes": "minute", "rows": "row", "columns": "column", "children": "child", "entries": "entry", "bytes": "byte", "documents": "document",
}

def main(path):
    with open(path, encoding="utf-8") as f:
        catalog = json.load(f)
    changed = 0
    for key, entry in catalog["strings"].items():
        if key.count("%lld") != 1:
            continue
        m = re.search(r"%lld (\w+)", key)
        if not m or m.group(1) not in NOUNS:
            continue
        one = key[:m.start(1)] + NOUNS[m.group(1)] + key[m.end(1):]
        en = entry.setdefault("localizations", {}).setdefault("en", {})
        want = {"plural": {
            "one": {"stringUnit": {"state": "translated", "value": one}},
            "other": {"stringUnit": {"state": "translated", "value": key}},
        }}
        if en.get("variations") != want:
            en.pop("stringUnit", None)
            en["variations"] = want
            changed += 1
    with open(path, "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "))
        f.write("\n")
    print(f"Plural forms: {changed} keys updated.")

if __name__ == "__main__":
    main(sys.argv[1])
