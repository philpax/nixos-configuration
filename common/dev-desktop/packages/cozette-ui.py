"""Rename a Cozette bitmap font to CozetteUI and take its advances from the bitmaps."""

import sys

from fontTools.ttLib import TTFont

FAMILY = "CozetteUI"

source, destination = sys.argv[1:]
font = TTFont(source)
strike = font["EBLC"].strikes[0]
pixels = strike.bitmapSizeTable.ppemX
units = font["head"].unitsPerEm

shared = {
    name: table.metrics
    for table in strike.indexSubTables
    if hasattr(table, "metrics")
    for name in table.names
}
for name, glyph in font["EBDT"].strikeData[0].items():
    metrics = getattr(glyph, "metrics", None) or shared[name]
    # Small metrics have one advance, big ones one for each direction.
    advance = metrics.Advance if hasattr(metrics, "Advance") else metrics.horiAdvance
    font["hmtx"][name] = (round(advance * units / pixels), font["hmtx"][name][1])

names = font["name"]
for record in list(names.names):
    if record.nameID in (1, 4, 16):
        names.setName(FAMILY, record.nameID, record.platformID, record.platEncID, record.langID)
    elif record.nameID == 6:
        names.setName(FAMILY, 6, record.platformID, record.platEncID, record.langID)
font.save(destination)
