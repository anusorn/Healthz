"""Generate every app-icon resource for omron-bp from ONE master image.

Usage:  python tools/make_icons.py [master.png|jpg] [--border PX]   (default master: tools/icon-master.jpg)

The master is a square image (ideally 1024x1024): yellow tile, red border, cuff/meter/bulb artwork.
Outputs (paths relative to the repo root):
  Android  app/src/main/res/mipmap-{mdpi..xxxhdpi}/ic_launcher.png, ic_launcher_round.png (legacy, full master)
           app/src/main/res/mipmap-{mdpi..xxxhdpi}/ic_launcher_foreground.png (adaptive foreground: artwork
           without the red border, scaled into the 66dp safe zone and feathered into the tile colour)
           app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml, ic_launcher_round.xml (adaptive icon)
           app/src/main/res/values/ic_launcher_colors.xml (background = yellow sampled from the master)
           app/src/main/res/drawable-nodpi/ic_graph_toggle.png (hide/show-graph button image;
           replaces the placeholder drawable/ic_graph_toggle.xml)
  Windows  Windows-CSharp/OmronBP/OmronBP/omronbp.ico (16..256 px, exe + Inno Setup installer icon)
           Windows/omronbp.ico, Windows/omronbp_icon.png (Python tkinter window icon)
The build files pick these up automatically when they exist (Android manifestPlaceholders, csproj
ApplicationIcon condition, Inno Setup #if FileExists, Python iconbitmap if present), so no other edits are needed.
Requires Pillow and numpy.
"""
import argparse, os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, 'Android', 'app', 'src', 'main', 'res')
DENS = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
ICO_SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
# ICO entries are written as classic BMP/DIB images: WPF's icon decoder rejects Pillow's default
# PNG-compressed entries ('The image is unrecognized'), which crashed the C# app at start-up.
ADAPTIVE_XML = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
'''

def sample_tile_colour(a, border):
    """Median colour of the strip just inside the border (the plain yellow tile)."""
    n = a.shape[0]; b = border + 8; w = max(8, n // 20)
    strips = [a[b:b + w, b:n - b], a[n - b - w:n - b, b:n - b]]
    return tuple(int(v) for v in np.median(np.concatenate([s.reshape(-1, 3) for s in strips]), axis=0))

def round_mask(img):
    n = img.size[0]; big = img.resize((n * 4, n * 4), Image.LANCZOS).convert('RGBA')
    m = Image.new('L', big.size, 0); ImageDraw.Draw(m).ellipse((0, 0, n * 4 - 1, n * 4 - 1), fill=255)
    big.putalpha(m); return big.resize((n, n), Image.LANCZOS)

def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('master', nargs='?', default=os.path.join(ROOT, 'tools', 'icon-master.jpg')); ap.add_argument('--border', type=int, default=None,
                    help='red border width in master pixels (default: 5%% of the size)')
    ap.add_argument('--fg-scale', type=float, default=0.66, help='inner artwork size as a fraction of the 108dp canvas')
    a = ap.parse_args()
    src = Image.open(a.master).convert('RGB')
    if src.size[0] != src.size[1]: sys.exit('master must be square')
    src = src.resize((1024, 1024), Image.LANCZOS)
    border = a.border if a.border is not None else 52
    arr = np.asarray(src); tile = sample_tile_colour(arr, border); hexc = '#%02X%02X%02X' % tile

    for d, s in DENS.items():
        out = os.path.join(RES, 'mipmap-' + d); os.makedirs(out, exist_ok=True)
        n = int(48 * s); im = src.resize((n, n), Image.LANCZOS)
        im.save(os.path.join(out, 'ic_launcher.png')); round_mask(im).save(os.path.join(out, 'ic_launcher_round.png'))
    inner = src.crop((border, border, 1024 - border, 1024 - border))
    C = 1296; fg = Image.new('RGB', (C, C), tile); sc = int(C * a.fg_scale)
    ic = inner.resize((sc, sc), Image.LANCZOS); f = 40
    mask = Image.new('L', (sc, sc), 0); ImageDraw.Draw(mask).rectangle((f, f, sc - f, sc - f), fill=255)
    fg.paste(ic, ((C - sc) // 2, (C - sc) // 2), mask.filter(ImageFilter.GaussianBlur(f / 2)))
    for d, s in DENS.items():
        n = int(108 * s); fg.resize((n, n), Image.LANCZOS).save(os.path.join(RES, 'mipmap-' + d, 'ic_launcher_foreground.png'))
    os.makedirs(os.path.join(RES, 'mipmap-anydpi-v26'), exist_ok=True)
    for name in ('ic_launcher', 'ic_launcher_round'):
        open(os.path.join(RES, 'mipmap-anydpi-v26', name + '.xml'), 'w').write(ADAPTIVE_XML)
    open(os.path.join(RES, 'values', 'ic_launcher_colors.xml'), 'w').write(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        '    <!-- Tile colour sampled from the icon master by tools/make_icons.py -->\n'
        '    <color name="ic_launcher_background">%s</color>\n</resources>\n' % hexc)
    os.makedirs(os.path.join(RES, 'drawable-nodpi'), exist_ok=True)
    src.resize((192, 192), Image.LANCZOS).save(os.path.join(RES, 'drawable-nodpi', 'ic_graph_toggle.png'), optimize=True)
    ph = os.path.join(RES, 'drawable', 'ic_graph_toggle.xml')
    if os.path.exists(ph): os.remove(ph)   # a PNG and an XML with the same name would clash

    src.save(os.path.join(ROOT, 'Windows-CSharp', 'OmronBP', 'OmronBP', 'omronbp.ico'), sizes=ICO_SIZES, bitmap_format='bmp')
    src.save(os.path.join(ROOT, 'Windows', 'omronbp.ico'), sizes=ICO_SIZES, bitmap_format='bmp')
    src.resize((256, 256), Image.LANCZOS).save(os.path.join(ROOT, 'Windows', 'omronbp_icon.png'), optimize=True)
    print('icons generated from', a.master, 'tile colour', hexc)

if __name__ == '__main__':
    main()
