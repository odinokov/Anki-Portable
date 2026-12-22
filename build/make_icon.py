"""Draws the project's own icon (two stacked cards, not the Anki logo).

Run: python build/make_icon.py   (needs Pillow)
Writes App/AppInfo/appicon.ico and appicon_128.png.
"""

from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).parent.parent / "App/AppInfo"

image = Image.new("RGBA", (1024, 1024))
draw = ImageDraw.Draw(image)
draw.rounded_rectangle((0, 0, 1023, 1023), 200, fill="#2b5c8a")
draw.rounded_rectangle((300, 150, 840, 700), 60, fill="#9cc3e6")
draw.rounded_rectangle((190, 310, 730, 870), 60, fill="#ffffff")
for y in (470, 590, 710):
    draw.rounded_rectangle((270, y, 650, y + 50), 25, fill="#2b5c8a")

icon = image.resize((256, 256), Image.LANCZOS)
# BMP entries: every NSIS version accepts them as a launcher icon.
icon.save(OUT / "appicon.ico", sizes=[(16, 16), (32, 32), (48, 48), (256, 256)], bitmap_format="bmp")
image.resize((128, 128), Image.LANCZOS).save(OUT / "appicon_128.png")
