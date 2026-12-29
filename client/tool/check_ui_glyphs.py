"""Check punctuation and symbols in all Dart UI sources against every Noto face."""
from pathlib import Path
import re
import unicodedata

from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]
fonts = sorted((ROOT / "assets/fonts").glob("Noto*.ttf"))
assert len(fonts) == 5
common = set.intersection(*(set(TTFont(path).getBestCmap()) for path in fonts))
seen, missing = set(), []
for path in sorted((ROOT / "lib").rglob("*.dart")):
    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        # Include escaped Unicode literals along with text in the source.
        for match in re.finditer(r"\\u(?:\{([0-9a-fA-F]+)\}|([0-9a-fA-F]{4}))", line):
            line += chr(int(match[1] or match[2], 16))
        for char in set(line):
            if unicodedata.category(char)[0] in "PS":
                seen.add(char)
                if ord(char) not in common:
                    missing.append(f"{path.relative_to(ROOT)}:{line_number} U+{ord(char):04X}")
print(f"Noto faces = {len(fonts)}, punctuation/symbols = {len(seen)}, missing = {len(missing)}")
if missing:
    raise SystemExit("\n".join(missing))
