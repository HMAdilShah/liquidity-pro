#!/usr/bin/env python3
"""Write four installable desk apps and their icons into a built site folder."""

import sys
import shutil
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

DESKS = [
    ("focus", "Desk 1", "Gold, silver, bitcoin, USDJPY", "#E0B33A", "1"),
    ("focus2", "Desk 2", "Euro, pound, gas, dollar, oil, US500, ETH, AUDNZD, AMD, INTC, NVDA, TSM, TSLA", "#4C8DFF", "2"),
    ("wide1", "Desk 3", "First half of the rest of the book", "#2EBF8A", "3"),
    ("wide2", "Desk 4", "Second half of the rest of the book", "#F08A3C", "4"),
]


def hex_rgb(value):
    value = value.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))


def draw_icon(path, color, digit, size):
    image = Image.new("RGBA", (size, size), (11, 14, 17, 255))
    draw = ImageDraw.Draw(image)
    pad = int(size * 0.12)
    draw.rounded_rectangle((pad, pad, size - pad, size - pad), radius=int(size * 0.22), fill=hex_rgb(color))
    font = ImageFont.load_default(int(size * 0.46))
    box = draw.textbbox((0, 0), digit, font=font)
    width = box[2] - box[0]
    height = box[3] - box[1]
    draw.text(((size - width) / 2 - box[0], (size - height) / 2 - box[1] - size * 0.02), digit, fill=(11, 14, 17, 255), font=font)
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path)


def write_icons(site):
    icons = site / "icons"
    for book, _name, _note, color, digit in DESKS:
        for size, suffix in ((192, "192"), (512, "512")):
            draw_icon(icons / f"desk-{book}-{suffix}.png", color, digit, size)
            draw_icon(icons / f"desk-{book}-maskable-{suffix}.png", color, digit, size)
        draw_icon(site / book / "favicon.png", color, digit, 64)


def manifest(base, book, name, note, color):
    scope = f"{base}{book}/"
    return """{
    "id": "%s",
    "name": "LiquidityPro %s",
    "short_name": "%s",
    "start_url": "%s",
    "scope": "%s",
    "display": "standalone",
    "background_color": "#0B0E11",
    "theme_color": "%s",
    "description": "%s. Manual trading observer. No order is sent.",
    "orientation": "any",
    "icons": [
        {"src": "../icons/desk-%s-192.png", "sizes": "192x192", "type": "image/png", "purpose": "any"},
        {"src": "../icons/desk-%s-512.png", "sizes": "512x512", "type": "image/png", "purpose": "any"},
        {"src": "../icons/desk-%s-maskable-192.png", "sizes": "192x192", "type": "image/png", "purpose": "maskable"},
        {"src": "../icons/desk-%s-maskable-512.png", "sizes": "512x512", "type": "image/png", "purpose": "maskable"}
    ]
}
""" % (scope, name, name, scope, scope, color, note, book, book, book, book)


def write_desks(site, base):
    if not base.endswith("/"):
        base += "/"
    root = (site / "index.html").read_text(encoding="utf-8")
    write_icons(site)
    desk_names = {"focus", "focus2", "wide1", "wide2"}
    shared_files = [
        path for path in site.iterdir()
        if path.is_file() and path.name not in {"index.html", "404.html"}
    ]
    shared_dirs = [
        path for path in site.iterdir()
        if path.is_dir() and path.name not in desk_names and path.name != ".git"
    ]
    for book, name, note, color, _digit in DESKS:
        folder = site / book
        folder.mkdir(parents=True, exist_ok=True)
        for path in shared_files:
            shutil.copy2(path, folder / path.name)
        for path in shared_dirs:
            target = folder / path.name
            if target.exists():
                shutil.rmtree(target)
            shutil.copytree(path, target)
        page = root
        page = page.replace('content="liquidity_pro"', 'content="%s"' % name)
        page = page.replace("<title>LiquidityPro</title>", "<title>LiquidityPro %s</title>" % name)
        page = page.replace('href="icons/Icon-192.png"', 'href="icons/desk-%s-192.png"' % book)
        page = page.replace('href="favicon.png"', 'href="%sfavicon.png"' % (base + book + "/"))
        page = page.replace('href="manifest.json"', 'href="%smanifest.webmanifest"' % (base + book + "/"))
        (folder / "index.html").write_text(page, encoding="utf-8")
        (folder / "manifest.webmanifest").write_text(manifest(base, book, name, note, color), encoding="utf-8")
        (folder / "404.html").write_text(page, encoding="utf-8")


def main():
    site = Path(sys.argv[1]).resolve()
    base = sys.argv[2] if len(sys.argv) > 2 else "/"
    write_desks(site, base)
    print("Wrote four desk apps into %s" % site)


if __name__ == "__main__":
    main()
