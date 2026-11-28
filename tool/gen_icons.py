#!/usr/bin/env python3
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SOURCE = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'assets' / 'logo_source.png'


def rounded(img: Image.Image, radius: int) -> Image.Image:
    mask = Image.new('L', img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, img.size[0] - 1, img.size[1] - 1], radius=radius, fill=255)
    out = Image.new('RGBA', img.size, (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def main() -> None:
    src = Image.open(SOURCE).convert('RGBA')
    if src.size != (1254, 1254):
        raise SystemExit(f'source must be 1254x1254, got {src.size}')
    bg = src.getpixel((2, 2))
    print(f'source bg: {bg}')

    logo = rounded(src.resize((512, 512), Image.NEAREST), 113)
    logo.save(ROOT / 'assets' / 'logo.png')

    master_body = rounded(src.resize((824, 824), Image.NEAREST), 185)
    master = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
    master.paste(master_body, (100, 100), master_body)
    appiconset = ROOT / 'macos' / 'Runner' / 'Assets.xcassets' / 'AppIcon.appiconset'
    for size in (16, 32, 64, 128, 256, 512, 1024):
        master.resize((size, size), Image.NEAREST).save(appiconset / f'app_icon_{size}.png')

    favicon = rounded(src.resize((64, 64), Image.NEAREST), 14)
    favicon.save(ROOT / 'web' / 'favicon.png')
    for size in (192, 512):
        rounded(src.resize((size, size), Image.NEAREST), round(113 * size / 512)).save(
            ROOT / 'web' / 'icons' / f'Icon-{size}.png')
    for size in (192, 512):
        inner = round(size * 2 / 3)
        pad = Image.new('RGBA', (size, size), bg)
        piece = rounded(src.resize((inner, inner), Image.NEAREST), round(185 * inner / 824))
        off = (size - inner) // 2
        pad.paste(piece, (off, off), piece)
        pad.save(ROOT / 'web' / 'icons' / f'Icon-maskable-{size}.png')

    for dpi, size in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        rounded(src.resize((size, size), Image.NEAREST), round(113 * size / 512)).save(
            ROOT / 'android' / 'app' / 'src' / 'main' / 'res' / f'mipmap-{dpi}' / 'ic_launcher.png')

    ico_sizes = [(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    master.save(ROOT / 'windows' / 'runner' / 'resources' / 'app_icon.ico', sizes=ico_sizes)

    bbox = master.getbbox()
    extent = (bbox[2] - bbox[0]) / master.size[0]
    corners = [master.getpixel(p)[3] for p in ((0, 0), (1023, 0), (0, 1023), (1023, 1023))]
    logo_corners = [logo.getpixel(p)[3] for p in ((0, 0), (511, 0), (0, 511), (511, 511))]
    print(f'mac artwork extent: {extent:.3f}')
    print(f'mac corner alpha: {corners}, logo corner alpha: {logo_corners}')
    maskable = Image.open(ROOT / 'web' / 'icons' / 'Icon-maskable-192.png')
    print(f'maskable corner alpha: {maskable.getpixel((0, 0))[3]}')
    if extent < 0.77:
        raise SystemExit('artwork extent below 0.77, Dock visibility risk')
    if any(corners) or any(logo_corners):
        raise SystemExit('corners must be transparent')
    print('done')


if __name__ == '__main__':
    main()