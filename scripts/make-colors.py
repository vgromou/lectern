#!/usr/bin/env python3
"""Generates LecternUI/Resources/Colors.xcassets from the palette below (Xcode-like, from the mockups)."""
import json, os, re, shutil, sys

PALETTE = {
    # name: (light, dark)
    "SyntaxKey": ("#0F68A0", "#4EB0CC"),
    "SyntaxString": ("#C41A16", "#FF8170"),
    "SyntaxNumber": ("#1C00CF", "#D9C97C"),
    "SyntaxLiteral": ("#AD3DA4", "#FF7AB2"),
    "SyntaxComment": ("#5D6C79", "#8C99A6"),
    "SyntaxTag": ("#0F68A0", "#4EB0CC"),
    "SyntaxAttribute": ("#AD3DA4", "#FF7AB2"),
    "SyntaxPunctuation": ("#6E6E73", "#A1A1A6"),
    "SyntaxMarkup": ("#AD3DA4", "#FF7AB2"),
    "SyntaxURL": ("#6E6E73", "#A1A1A6"),
    "SearchMatch": ("#FFE58F", "rgba(255,214,10,0.30)"),
    "SearchCurrent": ("#FF9F0A", "#FF9F0A"),
    "ErrorText": ("#B5001A", "#FF6961"),
    "ErrorBackground": ("rgba(215,0,21,0.07)", "rgba(255,69,58,0.12)"),
    "ErrorLine": ("rgba(255,59,48,0.13)", "rgba(255,69,58,0.20)"),
    "ErrorEdge": ("rgba(215,0,21,0.28)", "rgba(255,69,58,0.40)"),
    "LineNumber": ("#AEAEB2", "#636366"),
    "CodeBackground": ("#F6F6F8", "#26262A"),
    "Highlight": ("rgba(255,214,10,0.40)", "rgba(255,214,10,0.24)"),
}

def comps(v):
    v = v.strip()
    if v.startswith("#"):
        h = v[1:]
        r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
        a = 1.0
    else:
        m = re.match(r"rgba\(([^)]+)\)", v)
        r, g, b, a = [float(x) for x in m.group(1).split(",")]
    return {"red": f"{r/255:.3f}", "green": f"{g/255:.3f}", "blue": f"{b/255:.3f}", "alpha": f"{a:.3f}"}

root = os.path.join(os.path.dirname(__file__), "..", "LecternUI", "Resources", "Colors.xcassets")
if os.path.exists(root):
    shutil.rmtree(root)
os.makedirs(root)
json.dump({"info": {"author": "xcode", "version": 1}}, open(os.path.join(root, "Contents.json"), "w"), indent=2)
for name, (light, dark) in PALETTE.items():
    d = os.path.join(root, name + ".colorset")
    os.makedirs(d)
    data = {
        "colors": [
            {"color": {"color-space": "srgb", "components": comps(light)}, "idiom": "universal"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}], "color": {"color-space": "srgb", "components": comps(dark)}, "idiom": "universal"},
        ],
        "info": {"author": "xcode", "version": 1},
    }
    json.dump(data, open(os.path.join(d, "Contents.json"), "w"), indent=2)
print("wrote", len(PALETTE), "colors")
