"""Draws the app icon and writes every size macOS, iOS and Android need.

Run from app/: python3 tool/make_icons.py   (needs Pillow)
The icon is drawn from shapes only, so it carries no third-party licence.
"""

from pathlib import Path

from PIL import Image, ImageDraw

S = 4096  # drawn large, scaled down


def gradient(size, top, bottom):
    img = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / (size - 1)
        img.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return img.resize((size, size))


def board(scale):
    """The mark: a 3x3 grid with filled-in cells inside scanner brackets."""
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    side = S * scale
    x0 = (S - side) / 2
    cell = side / 3
    d.rounded_rectangle((x0, x0, x0 + side, x0 + side), side * 0.11, fill="white")
    line = side * 0.022
    for i in (1, 2):
        p = x0 + i * cell
        d.rectangle((p - line / 2, x0 + side * 0.07, p + line / 2, x0 + side * 0.93), fill="#C5CAE9")
        d.rectangle((x0 + side * 0.07, p - line / 2, x0 + side * 0.93, p + line / 2), fill="#C5CAE9")
    printed, solved = "#1A1F36", "#1746FF"
    marks = {(0, 0): printed, (2, 0): solved, (1, 1): solved, (0, 2): solved, (2, 2): printed, (1, 0): printed}
    pad = cell * 0.24
    for (cx, cy), colour in marks.items():
        d.rounded_rectangle(
            (x0 + cx * cell + pad, x0 + cy * cell + pad, x0 + (cx + 1) * cell - pad, x0 + (cy + 1) * cell - pad),
            cell * 0.12,
            fill=colour,
        )
    gap, arm, w = side * 0.085, side * 0.2, round(side * 0.045)
    a, b = x0 - gap, x0 + side + gap
    green = "#00E676"
    for sx, sy in ((a, a), (b, a), (b, b), (a, b)):
        dx = arm if sx == a else -arm
        dy = arm if sy == a else -arm
        d.line([(sx + dx, sy), (sx, sy), (sx, sy + dy)], fill=green, width=w, joint="curve")
        r = w / 2
        for px, py in ((sx + dx, sy), (sx, sy), (sx, sy + dy)):
            d.ellipse((px - r, py - r, px + r, py + r), fill=green)
    return img


def tile(inset, radius, scale):
    """The mark on a rounded gradient tile, [inset] from the canvas edge."""
    bg = gradient(S, (0x4F, 0x6B, 0xFF), (0x1B, 0x1F, 0x6B)).convert("RGBA")
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle((inset * S, inset * S, S - inset * S, S - inset * S), radius * S, fill=255)
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(bg, (0, 0), mask)
    out.alpha_composite(board(scale))
    return out


def save(img, path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path, optimize=True)


mac = tile(100 / 1024, 185 / 1024, 0.44)
for size in (16, 32, 64, 128, 256, 512, 1024):
    save(mac, Path(f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png"), size)

# iOS rounds the corners itself and refuses an icon with transparency.
ios = tile(0, 0, 0.5).convert("RGB")
for path in Path("ios/Runner/Assets.xcassets/AppIcon.appiconset").glob("*.png"):
    points, factor = path.stem.removeprefix("Icon-App-").split("@")
    save(ios, path, round(float(points.split("x")[0]) * int(factor.removesuffix("x"))))

res = Path("android/app/src/main/res")
legacy = tile(0.04, 0.2, 0.5)
foreground = board(0.36)
for name, dp in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
    save(legacy, res / f"mipmap-{name}/ic_launcher.png", round(48 * dp))
    save(foreground, res / f"mipmap-{name}/ic_launcher_foreground.png", round(108 * dp))
