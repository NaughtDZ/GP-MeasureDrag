"""Generate PNG toolbar icons + README screenshot for GP-MeasureDrag."""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON_DIR = os.path.join(ROOT, "icon")
DOCS_DIR = os.path.join(ROOT, "docs")
os.makedirs(ICON_DIR, exist_ok=True)
os.makedirs(DOCS_DIR, exist_ok=True)

BG      = (21, 26, 34, 255)
BORDER  = (43, 54, 72, 255)
GRID    = (47, 65, 89, 255)
ACCENT  = (79, 142, 247, 255)
ORANGE  = (255, 140, 43, 255)


def draw_icon(size, bright=1.0, active=False):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    k = size / 64.0

    bg = tuple(min(255, int(c * bright)) for c in BG[:3]) + (255,)
    border = (255, 140, 43, 255) if active else BORDER

    d.rounded_rectangle(
        [1 * k, 1 * k, 63 * k, 63 * k],
        radius=12 * k, fill=bg, outline=border, width=max(1, int(2 * k)),
    )
    d.line([18 * k, 14 * k, 18 * k, 50 * k], fill=GRID, width=max(1, int(2 * k)))
    d.line([46 * k, 14 * k, 46 * k, 50 * k], fill=GRID, width=max(1, int(2 * k)))
    d.line([32 * k, 11 * k, 32 * k, 53 * k], fill=ACCENT, width=max(1, int(3 * k)))

    d.rounded_rectangle([25 * k, 27 * k, 39 * k, 37 * k], radius=3 * k, fill=ORANGE)
    d.polygon([(20 * k, 32 * k), (25 * k, 27 * k), (25 * k, 37 * k)], fill=ORANGE)
    d.polygon([(44 * k, 32 * k), (39 * k, 27 * k), (39 * k, 37 * k)], fill=ORANGE)
    return img


def make_strip(size):
    """REAPER toolbar icon = 3 states side by side: normal / hover / active."""
    img = Image.new("RGBA", (size * 3, size), (0, 0, 0, 0))
    img.paste(draw_icon(size, 1.0, False), (0, 0))
    img.paste(draw_icon(size, 1.35, False), (size, 0))
    img.paste(draw_icon(size, 1.6, True), (size * 2, 0))
    return img


# REAPER toolbar icon strips: 90x30, 150% -> 135x45, 200% -> 180x60
make_strip(30).save(os.path.join(ICON_DIR, "GP_MeasureDrag.png"))
make_strip(45).save(os.path.join(ICON_DIR, "GP_MeasureDrag_150.png"))
make_strip(60).save(os.path.join(ICON_DIR, "GP_MeasureDrag_200.png"))

# 单独图标（README / 预览用）
draw_icon(60).save(os.path.join(ICON_DIR, "GP_MeasureDrag_preview.png"))
print("icons ok")

# README screenshot
src = (r"C:\Users\Naught\.dsh\attachments\v1\objects\f4"
       r"\f42a1c52f8b1185cf61060bb5fb372fd00d678ad13e3fbd945cad202f2c1d58b")
if os.path.exists(src):
    img = Image.open(src).convert("RGB")
    w, h = img.size
    tw = 1400
    img = img.resize((tw, int(h * tw / w)), Image.LANCZOS)
    img.save(os.path.join(DOCS_DIR, "screenshot.png"))
    print("screenshot", img.size)
else:
    print("screenshot source missing")
