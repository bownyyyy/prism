"""Build Prism's six offline TTF faces from the licensed local WOFF2 subsets.

Run with Python 3.12 and tool/requirements-fonts.txt. No OS fonts or network
resources are used. The same conversion can be checked without rewriting files.
"""

from argparse import ArgumentParser
from hashlib import sha256
from html.parser import HTMLParser
from io import BytesIO
from pathlib import Path

from fontTools.merge import Merger
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

CLIENT = Path(__file__).resolve().parents[1]
SOURCE = CLIENT.parent / "app" / "fonts"
DEST = CLIENT / "assets" / "fonts"
STYLES = {400: "Regular", 500: "Medium", 600: "SemiBold"}
# The prototypes use Unicode instead of SVG for some controls. Flutter draws
# these with PrismIcon or a border. No font fallback is needed for the controls.
VECTORS = set("←→↔▍□●✓")


class PrototypeText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.text = set()
        self.skip = False

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style"):
            self.skip = True

    def handle_endtag(self, tag):
        if tag in ("script", "style"):
            self.skip = False

    def handle_data(self, data):
        if not self.skip:
            self.text.update(data)


def required_text():
    sample = PrototypeText()
    folder = CLIENT.parents[1] / "docs/next/redesign-2.0/prototypes"
    for path in sorted(folder.glob("prism-v3-*.html")):
        sample.feed(path.read_text(encoding="utf-8"))
    for path in (CLIENT / "lib").rglob("*.dart"):
        # Include every Chinese character authored in the gallery and controls.
        sample.text.update(c for c in path.read_text(encoding="utf-8")
                           if "\u4e00" <= c <= "\u9fff")
    return {ord(c) for c in sample.text - VECTORS if not c.isspace()}


def serialize(font):
    buffer = BytesIO()
    font.flavor = None
    font.recalcTimestamp = False
    font.save(buffer)
    return buffer.getvalue()


def noto(family, weight):
    # Both subsets are from the same release, with identical UPM and axis maps.
    # Freeze before combining so neither HVAR nor the default thin face survives.
    parts, coverage, created, modified = [], set(), [], []
    for subset in ("latin", "chinese-simplified"):
        font = TTFont(SOURCE / f"{family}-{subset}.woff2", recalcTimestamp=False)
        axis, = font["fvar"].axes
        if axis.axisTag != "wght" or not axis.minValue <= weight <= axis.maxValue:
            raise ValueError(f"Unsupported axis in {family} {subset}")
        coverage.update(font.getBestCmap())
        created.append(font["head"].created)
        modified.append(font["head"].modified)
        instantiateVariableFont(font, {"wght": weight}, inplace=True, static=True)
        # Both files describe U+0020/U+00A0. Keep a single Latin mapping.
        if subset != "latin":
            for table in font["cmap"].tables:
                for code in (32, 160):
                    table.cmap.pop(code, None)
        parts.append(BytesIO(serialize(font)))

    merger = Merger()
    # No vertical layout in the client. BASE/STAT refer to the source subsets.
    merger.options.drop_tables = ["BASE", "STAT", "vhea", "vmtx"]
    result = merger.merge(parts)
    # Merger always assigns the current time to both fields, independently of
    # TTFont.recalcTimestamp. Restore the original build range for stable bytes.
    result["head"].created = min(created)
    result["head"].modified = max(modified)
    if set(result.getBestCmap()) != coverage:
        raise ValueError("Cmap changed during merge")
    result["OS/2"].usWeightClass = weight
    result["OS/2"].fsSelection &= ~0x60
    if weight == 400:
        result["OS/2"].fsSelection |= 0x40
    result["head"].macStyle = 0
    # The source names contain Thin/ExtraLight. Correct legacy, typographic,
    # full and PostScript names, including for engines ignoring the manifest.
    style = STYLES[weight]
    family_name = f"Noto {family} SC"
    full = f"{family_name} {style}"
    ps_name = f"Noto{family}SC-{style}"
    names = result["name"]
    for record in list(names.names):
        if record.nameID in (1, 2, 3, 4, 6, 16, 17, 25) or record.nameID >= 256:
            names.names.remove(record)
    for key, value in {
        1: family_name if weight == 400 else full,
        2: "Regular",
        3: f"Prism;{ps_name};{result['head'].fontRevision:.3f}",
        4: full, 6: ps_name, 16: family_name, 17: style,
    }.items():
        names.setName(value, key, 3, 1, 0x409)
    return ps_name, serialize(result)


def prepare(check):
    required = required_text()
    if not check:
        (DEST / "LICENSES").mkdir(parents=True, exist_ok=True)

    def output(path, data):
        if check:
            if not path.exists() or path.read_bytes() != data:
                raise ValueError(f"Asset needs regeneration: {path}")
        else:
            path.write_bytes(data)

    def validate(name, data, weight, italic=False):
        font = TTFont(BytesIO(data))
        cmap = font.getBestCmap()
        expected = set(map(ord, "Prism")) if italic else required
        missing = expected - cmap.keys()
        if missing:
            raise ValueError(f"{name} missing {''.join(map(chr, sorted(missing)))}")
        if ("fvar" in font or font["OS/2"].usWeightClass != weight
                or bool(font["OS/2"].fsSelection & 1) != italic):
            raise ValueError(f"Unexpected face metadata for {name}")
        if name.startswith("NotoSans"):
            # The source already uses tabular digits (no tnum substitution).
            widths = {font["hmtx"][cmap[c]][0] for c in range(48, 58)}
            if len(widths) != 1:
                raise ValueError("Non-tabular Sans figures")
        output(DEST / (name + ".ttf"), data)
        print(f"{name} {weight}: {len(cmap)} codepoints, {len(data)} bytes, "
              f"sha256 {sha256(data).hexdigest()}", flush=True)

    for license_path in sorted(SOURCE.glob("*OFL*.txt")):
        output(DEST / "LICENSES" / license_path.name, license_path.read_bytes())
    # Gelasio is already a static italic, locally named Prism Book. Keep its
    # copyright and internal names intact. pubspec supplies the UI family alias.
    brand = TTFont(SOURCE / "book-italic.woff2", recalcTimestamp=False)
    validate("Gelasio-Italic", serialize(brand), 400, italic=True)
    for family, weights in [("Sans", (400, 500, 600)), ("Serif", (500, 600))]:
        for weight in weights:
            name, data = noto(family, weight)
            validate(name, data, weight)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    prepare(parser.parse_args().check)
