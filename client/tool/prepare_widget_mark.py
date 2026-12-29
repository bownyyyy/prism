"""Generate the launcher's Prism wordmark from the bundled OFL Gelasio italic.

Static glyph outlines avoid loading a font or sending bitmaps over Binder.
All color tokens are defined by the Android widget's day/night resources.
"""
from pathlib import Path
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]
target = ROOT / 'android/app/src/main/res/drawable/agenda_mark.xml'
font = TTFont(ROOT / 'assets/fonts/Gelasio-Italic.ttf')
glyphs = font.getGlyphSet()
units = font['head'].unitsPerEm
x = 0
paths = []
for char in 'Prism':
    glyph = glyphs[font.getBestCmap()[ord(char)]]
    pen = SVGPathPen(glyphs, ntos=lambda n: str(round(n)))
    glyph.draw(TransformPen(pen, (1, 0, 0, -1, x + units*.08, units*.84)))
    paths.append(pen.getCommands())
    x += glyph.width
width = round(x + units*.16)
height = round(units*1.08)
xml = f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Gelasio Italic, SIL OFL. Regenerate with tool/prepare_widget_mark.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{round(width * 17 / units)}dp" android:height="{round(height*17/units)}dp"
    android:viewportWidth="{width}" android:viewportHeight="{height}">
    <path android:fillColor="@color/agenda_ink"
        android:pathData="{' '.join(paths)}" />
</vector>
'''
target.write_text(xml, encoding='utf8')
