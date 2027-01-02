"""Makes the fonts for the other icon styles a look can pick.

The app draws icons from the Lucide font. A look can ask for thinner, bolder,
filled or two-shade ones. Those are five small fonts in app/assets/fonts/Icons
with the same character codes, holding only the icons the app uses. Thin and
bold are Lucide at other weights; filled and two-shade are Phosphor (MIT).

Run this after an icon the app did not have before is used in app/lib
(app/test/dress_test.dart fails until then). A new icon also needs a line in
map.txt: its Lucide name, then the Phosphor one that looks like it.

    python3 -m venv venv && venv/bin/pip install fonttools
    npm pack @phosphor-icons/web@2.1.2 && tar xf phosphor-icons-web-2.1.2.tgz
    venv/bin/python scripts/icon-fonts/build.py <the unpacked "package" folder>
"""
import functools
import glob
import json
import os
import re
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.join(HERE, "..", "..", "app")
OUT = os.path.join(APP, "assets", "fonts", "Icons")
UPM = 1024

# Signs with no inside to fill: these stay lines in every style.
PLAIN = set("""
x plus minus check checkCheck chevronRight chevronDown chevronUp chevronLeft chevronsUpDown
chevronsDownUp arrowUp arrowDown arrowLeft arrowRight arrowLeftRight arrowRightLeft arrowUpDown
arrowUpToLine arrowDownAZ cornerDownRight cornerLeftUp moveRight moveUpRight ellipsis dot
circleSmall rotateCcw rotateCw refreshCw undo2 externalLink download textAlignStart textAlignCenter
textAlignEnd alignLeft bold heading type hash code braces brackets parentheses variable regex list
listTree listTodo textSearch binary atSign link link2 gitBranch gitBranchPlus gitMerge
gitPullRequest gitPullRequestDraft gitPullRequestClosed gitCommitHorizontal gitCompareArrows
gitGraph fileDiff maximize maximize2 minimize2 terminal textCursor textCursorInput loaderCircle
circle circleDashed circleDot square squareRoundCorner frame scan sendToBack bringToFront
rectangleHorizontal triangle diamond hexagon columns2 columns3 rows2 rows3 split spline workflow
history radioTower aArrowUp aArrowDown folderTree fileBraces chartLine chartArea
""".split())


def used_icons():
    used = set()
    for path in glob.glob(APP + "/lib/**/*.dart", recursive=True):
        used |= set(re.findall(r"LucideIcons300\.([A-Za-z0-9]+)", open(path, encoding="utf-8").read()))
    return sorted(used)


def phosphor(root, kind):
    """A Phosphor font, and its icons by name."""
    font = TTFont(f"{root}/src/{kind}/Phosphor-{kind.capitalize()}.ttf")
    names = {}
    for icon in json.load(open(f"{root}/src/{kind}/selection.json"))["icons"]:
        for name in icon["properties"]["name"].split(","):
            names[name.strip().replace("-" + kind, "")] = icon["properties"]
    return font, names, font.getBestCmap()


def drawn(font, name, scale):
    """One sign, in the middle of a square of ours."""
    k = UPM / font["head"].unitsPerEm * scale
    dx = (UPM - font["hmtx"][name][0] * k) / 2
    dy = UPM / 2 - (font["hhea"].ascent + font["hhea"].descent) / 2 * k
    pen = TTGlyphPen(None)
    font.getGlyphSet()[name].draw(TransformPen(Cu2QuPen(pen, 1.0), (k, 0, 0, k, dx, dy)))
    return pen.glyph()


def write(family, used, codes, pick):
    order, cmap, glyphs = [".notdef"], {}, {".notdef": TTGlyphPen(None).glyph()}
    for icon in used:
        name = "i" + icon
        order.append(name)
        # An icon with nothing to draw still needs its place, or another
        # font would draw a box for it.
        glyphs[name] = pick(icon) or TTGlyphPen(None).glyph()
        cmap[codes[icon]] = name
    font = FontBuilder(UPM, isTTF=True)
    font.setupGlyphOrder(order)
    font.setupCharacterMap(cmap)
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics({name: (UPM, 0) for name in order})
    font.setupHorizontalHeader(ascent=UPM, descent=0)
    font.setupNameTable({"familyName": family, "styleName": "Regular"})
    font.setupOS2(sTypoAscender=UPM, sTypoDescender=0, usWinAscent=UPM, usWinDescent=0)
    font.setupPost()
    for name in order:
        font.font["hmtx"][name] = (UPM, getattr(font.font["glyf"][name], "xMin", 0) or 0)
    path = os.path.join(OUT, family + ".ttf")
    font.save(path)
    print(f"{family}.ttf: {len(cmap)} icons, {os.path.getsize(path) // 1024} KB")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    config = json.load(open(APP + "/.dart_tool/package_config.json"))
    lucide = next(p["rootUri"] for p in config["packages"] if p["name"] == "lucide_icons_flutter").removeprefix("file://")
    source = open(lucide + "/lib/lucide_icons_300.dart", encoding="utf-8").read()
    codes = {name: int(code, 0) for name, code in re.findall(r"IconData\s+(\w+)\s*=\s*(?:const\s+)?\w+\(\s*(0x[0-9a-fA-F]+|\d+)", source)}
    used = used_icons()
    twins = dict(line.split() for line in open(HERE + "/map.txt") if line.strip())
    missing = [icon for icon in used if icon not in twins and icon not in PLAIN]
    if missing:
        sys.exit("Not in map.txt: " + ", ".join(missing))

    @functools.cache
    def weight(number):
        font = TTFont(f"{lucide}/assets/build_font/LucideVariable-w{number}.ttf")
        cmap = font.getBestCmap()
        return lambda icon: drawn(font, cmap[codes[icon]], 1.0)

    fill, fill_names, fill_cmap = phosphor(sys.argv[1], "fill")
    duo, duo_names, duo_cmap = phosphor(sys.argv[1], "duotone")

    def filled(icon):
        return weight(500)(icon) if icon in PLAIN else drawn(fill, fill_cmap[fill_names[twins[icon]]["code"]], 1.12)

    def layer(index):
        def pick(icon):
            if icon in PLAIN:
                return weight(400)(icon) if index else None
            icon = duo_names[twins[icon]]
            shades = icon.get("codes") or [icon["code"]]
            if len(shades) == 1:
                return drawn(duo, duo_cmap[shades[0]], 1.12) if index else None
            return drawn(duo, duo_cmap[shades[index]], 1.12)

        return pick

    write("SommeThin", used, codes, weight(200))
    write("SommeBold", used, codes, weight(600))
    write("SommeFill", used, codes, filled)
    write("SommeDuoBack", used, codes, layer(0))
    write("SommeDuo", used, codes, layer(1))


if __name__ == "__main__":
    main()
