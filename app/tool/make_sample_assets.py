#!/usr/bin/env python3
"""Generates the bundled sample puzzle: a still image, a short video and
ground truth.

Everything is drawn by this script, so the outputs contain no third-party
material. Needs Pillow, numpy and an ffmpeg binary with libx264.

    python3 tool/make_sample_assets.py

Outputs (in assets/samples/):
    sudoku.jpg   1280x960 synthetic photo of a printed puzzle
    sudoku.mp4   1280x720, 30 fps, 5 s, the same page under a moving camera
    sudoku.json  puzzle, solution and the grid corners in sudoku.jpg
"""

import json
import math
import random
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

SEED = 20261228
OUT = Path(__file__).resolve().parent.parent / "assets" / "samples"
FONT_CANDIDATES = [
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
]

PAGE = 1400  # page side in pixels
GRID0, GRID1 = 160, 1240  # outer grid border on the page


def candidates(grid, i):
    r, c = divmod(i, 9)
    used = set(grid[r * 9 : r * 9 + 9]) | set(grid[c::9])
    br, bc = r - r % 3, c - c % 3
    for dr in range(3):
        used |= set(grid[(br + dr) * 9 + bc : (br + dr) * 9 + bc + 3])
    return [d for d in range(1, 10) if d not in used]


def count_solutions(grid, limit=2):
    best, best_c = -1, None
    for i in range(81):
        if grid[i] == 0:
            cs = candidates(grid, i)
            if best_c is None or len(cs) < len(best_c):
                best, best_c = i, cs
                if len(cs) <= 1:
                    break
    if best_c is None:
        return 1
    total = 0
    for d in best_c:
        grid[best] = d
        total += count_solutions(grid, limit - total)
        grid[best] = 0
        if total >= limit:
            break
    return total


def fill(grid, rng):
    for i in range(81):
        if grid[i] == 0:
            cs = candidates(grid, i)
            rng.shuffle(cs)
            for d in cs:
                grid[i] = d
                if fill(grid, rng):
                    return True
                grid[i] = 0
            return False
    return True


def make_puzzle(rng, clues=30):
    solution = [0] * 81
    assert fill(solution, rng)
    puzzle = solution[:]
    order = list(range(81))
    rng.shuffle(order)
    for i in order:
        if sum(1 for v in puzzle if v) <= clues:
            break
        keep = puzzle[i]
        puzzle[i] = 0
        if count_solutions(puzzle[:]) != 1:
            puzzle[i] = keep
    assert count_solutions(puzzle[:]) == 1
    return puzzle, solution


def load_font(size):
    for path in FONT_CANDIDATES:
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    sys.exit("no usable font found; edit FONT_CANDIDATES")


def draw_page(puzzle):
    page = Image.new("RGB", (PAGE, PAGE), (246, 243, 236))
    d = ImageDraw.Draw(page)
    d.text((GRID0, 60), "SUDOKU", font=load_font(56), fill=(40, 40, 44))
    d.text((GRID1 - 250, 78), "No. 1 · sample", font=load_font(34), fill=(110, 110, 116))
    cell = (GRID1 - GRID0) / 9
    for i in range(10):
        w = 9 if i % 3 == 0 else 3
        p = round(GRID0 + i * cell)
        d.line([(p, GRID0 - 4), (p, GRID1 + 4)], fill=(20, 20, 24), width=w)
        d.line([(GRID0 - 4, p), (GRID1 + 4, p)], fill=(20, 20, 24), width=w)
    font = load_font(84)
    for i, v in enumerate(puzzle):
        if v:
            r, c = divmod(i, 9)
            d.text(
                (GRID0 + (c + 0.5) * cell, GRID0 + (r + 0.5) * cell),
                str(v), font=font, fill=(24, 24, 28), anchor="mm",
            )
    d.text((GRID0, GRID1 + 40), "Fill every row, column and box with 1 to 9.",
           font=load_font(34), fill=(110, 110, 116))
    return page


def desk(size, rng):
    w, h = size
    base = np.zeros((h, w, 3), dtype=np.float32)
    base[:] = (92, 70, 52)
    ys = np.arange(h, dtype=np.float32)[:, None]
    xs = np.arange(w, dtype=np.float32)[None, :]
    grain = 9 * np.sin(ys / 7.0 + 3 * np.sin(xs / 190.0)) + 5 * np.sin(ys / 23.0 + xs / 310.0)
    base += grain[..., None]
    base += rng.normal(0, 2.5, size=(h, w, 1)).astype(np.float32)
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8))


def perspective_coeffs(dst_quad, src_quad):
    """Coefficients for Image.transform mapping output (dst) to input (src)."""
    a, b = [], []
    for (x, y), (u, v) in zip(dst_quad, src_quad):
        a.append([x, y, 1, 0, 0, 0, -u * x, -u * y])
        a.append([0, 0, 0, x, y, 1, -v * x, -v * y])
        b += [u, v]
    return np.linalg.solve(np.array(a, dtype=np.float64), np.array(b, dtype=np.float64))


def page_to_frame(page_quad, pt):
    """Maps a page pixel to the frame, given where the page corners land."""
    src = [(0, 0), (PAGE, 0), (PAGE, PAGE), (0, PAGE)]
    co = perspective_coeffs(src, page_quad)
    x, y = pt
    den = co[6] * x + co[7] * y + 1
    return ((co[0] * x + co[1] * y + co[2]) / den, (co[3] * x + co[4] * y + co[5]) / den)


def compose(page, background, page_quad, light=1.0):
    size = background.size
    src = [(0, 0), (PAGE, 0), (PAGE, PAGE), (0, PAGE)]
    co = perspective_coeffs(page_quad, src)
    warped = page.transform(size, Image.PERSPECTIVE, tuple(co), Image.BICUBIC)
    mask = Image.new("L", (PAGE, PAGE), 255).transform(
        size, Image.PERSPECTIVE, tuple(co), Image.BICUBIC)
    shadow = mask.filter(ImageFilter.GaussianBlur(14))
    frame = background.copy()
    dark = Image.new("RGB", size, (30, 22, 16))
    frame.paste(dark, (10, 14), shadow.point(lambda v: int(v * 0.55)))
    frame.paste(warped, (0, 0), mask)
    # Uneven lighting, as from a lamp on one side.
    w, h = size
    xs = np.linspace(0, 1, w, dtype=np.float32)[None, :, None]
    ys = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    gain = light * (1.06 - 0.22 * xs - 0.10 * ys)
    arr = np.asarray(frame, dtype=np.float32) * gain
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


def quad(center, half, angle, tilt_x, tilt_y):
    """Corners (TL, TR, BR, BL) of the page under a simple camera pose."""
    cx, cy = center
    pts = []
    for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        x, y = sx * half, sy * half
        scale = 1 + tilt_x * sx + tilt_y * sy
        x, y = x * scale, y * scale
        ca, sa = math.cos(angle), math.sin(angle)
        pts.append((cx + x * ca - y * sa, cy + x * sa + y * ca))
    return pts


def grid_corners(page_quad):
    corners = [(GRID0, GRID0), (GRID1, GRID0), (GRID1, GRID1), (GRID0, GRID1)]
    return [[round(v, 2) for v in page_to_frame(page_quad, c)] for c in corners]


def main():
    rng = random.Random(SEED)
    nrng = np.random.default_rng(SEED)
    puzzle, solution = make_puzzle(rng)
    page = draw_page(puzzle)
    OUT.mkdir(parents=True, exist_ok=True)

    # Still image.
    still_quad = quad((640, 488), 400, math.radians(-4.0), 0.035, 0.05)
    still = compose(page, desk((1280, 960), nrng), still_quad)
    noise = nrng.normal(0, 2.0, size=(960, 1280, 1))
    still = Image.fromarray(
        np.clip(np.asarray(still, dtype=np.float32) + noise, 0, 255).astype(np.uint8))
    still.save(OUT / "sudoku.jpg", quality=88, optimize=True)

    # Video: the camera drifts, rotates and tilts over five seconds.
    fps, seconds = 30, 5
    background = desk((1280, 720), nrng)
    ff = subprocess.Popen(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
         "-s", "1280x720", "-r", str(fps), "-i", "-", "-an",
         "-c:v", "libx264", "-profile:v", "main", "-pix_fmt", "yuv420p",
         "-crf", "28", "-preset", "slow", "-g", "30", "-bf", "0",
         "-movflags", "+faststart",
         "-metadata", "title=Sudoku AR sample", str(OUT / "sudoku.mp4")],
        stdin=subprocess.PIPE)
    for n in range(fps * seconds):
        t = n / (fps * seconds)
        phase = 2 * math.pi * t
        q = quad(
            (640 + 70 * math.sin(phase), 360 + 22 * math.sin(2 * phase)),
            300 + 22 * math.sin(phase + 1.0),
            math.radians(7 * math.sin(phase)),
            0.05 * math.sin(phase + 0.5),
            0.04 + 0.04 * math.cos(phase),
        )
        frame = compose(page, background, q, light=1.0 + 0.04 * math.sin(3 * phase))
        ff.stdin.write(frame.tobytes())
    ff.stdin.close()
    if ff.wait() != 0:
        sys.exit("ffmpeg failed")

    (OUT / "sudoku.json").write_text(json.dumps({
        "puzzle": "".join(map(str, puzzle)),
        "solution": "".join(map(str, solution)),
        "image": {"file": "sudoku.jpg", "width": 1280, "height": 960,
                  "corners": grid_corners(still_quad)},
        "video": {"file": "sudoku.mp4", "width": 1280, "height": 720,
                  "fps": fps, "frames": fps * seconds},
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
