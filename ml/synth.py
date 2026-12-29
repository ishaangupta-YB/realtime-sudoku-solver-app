"""Synthetic sudoku photos: renders a puzzle, then simulates the camera and
the grid detector's imperfect rectification to a 450x450 image."""

import functools

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from torchvision.datasets import MNIST

from fetch_data import DATA, font_file, manifest
from preprocess import WARPED


def font_paths(role):
    return [str(font_file(path)) for r, path in manifest() if r == role]


@functools.lru_cache(maxsize=None)
def mnist_digits(train):
    """Handwritten 1..9 as (images uint8 [n, 28, 28], labels)."""
    data = MNIST(DATA / "mnist", train=train)
    images, labels = data.data.numpy(), data.targets.numpy()
    keep = labels > 0
    return images[keep], labels[keep]


def _load_font(path, size, rng):
    font = ImageFont.truetype(path, size)
    try:
        axes = font.get_variation_axes()
    except OSError:
        return font
    values = []
    for axis in axes:
        tag = axis.get("name", b"")
        tag = tag.decode() if isinstance(tag, bytes) else tag
        if "eight" in tag or tag == "wght":
            low = max(axis["minimum"], 300)
            high = min(axis["maximum"], 800)
            values.append(float(rng.uniform(low, max(low, high))))
        else:
            values.append(axis["default"])
    font.set_variation_by_axes(values)
    return font


def _sized_font(path, ink_height, rng):
    """A font whose '8' is about `ink_height` pixels tall."""
    probe = ImageFont.truetype(path, 100)
    box = probe.getbbox("8")
    size = max(8, round(100 * ink_height / max(1, box[3] - box[1])))
    return _load_font(path, size, rng)


def render_grid(rng, fonts, handwriting, handwriting_rate):
    """Returns (canvas uint8, grid corners in canvas pixels, 81 labels, 81
    flags marking handwritten cells)."""
    cell = int(rng.integers(60, 101))
    side = 9 * cell
    margin = cell
    paper = int(rng.integers(165, 256))
    ink = int(rng.integers(0, 90))
    canvas = Image.new("L", (side + 2 * margin, side + 2 * margin), paper)
    draw = ImageDraw.Draw(canvas)

    if rng.random() < 0.15:  # shaded alternate boxes
        shade = paper - int(rng.integers(15, 45))
        for box in range(9):
            if box % 2 == rng.integers(0, 2):
                bx, by = margin + (box % 3) * 3 * cell, margin + (box // 3) * 3 * cell
                draw.rectangle([bx, by, bx + 3 * cell, by + 3 * cell], fill=shade)

    thin = int(rng.integers(1, max(2, cell // 22) + 1))
    thick = thin if rng.random() < 0.1 else thin + int(rng.integers(1, cell // 12 + 2))
    outer = thick + int(rng.integers(0, 3))
    thin_ink = ink if rng.random() < 0.6 else int(rng.integers(ink, 170))
    for i in range(10):
        width, colour = (thin, thin_ink) if i % 3 else (thick, ink)
        if i in (0, 9):
            width = outer
        p = margin + i * cell
        half = width // 2
        draw.rectangle([p - half, margin - half, p - half + width - 1, margin + side + half], fill=colour)
        draw.rectangle([margin - half, p - half, margin + side + half, p - half + width - 1], fill=colour)

    if rng.random() < 0.5:  # clutter around the puzzle
        clutter_font = ImageFont.truetype(str(rng.choice(fonts)), int(cell * 0.4))
        for _ in range(int(rng.integers(1, 8))):
            x = int(rng.integers(0, side + margin))
            y = int(rng.choice([rng.integers(0, margin // 2), side + margin + rng.integers(margin // 3, margin // 2)]))
            draw.text((x, y), str(rng.integers(0, 10**6)), font=clutter_font, fill=ink)

    labels = np.zeros(81, np.int64)
    handwritten = np.zeros(81, bool)
    givens = rng.random(81) < rng.uniform(0.2, 0.6)
    printed_height = cell * rng.uniform(0.36, 0.74)
    font = _sized_font(str(rng.choice(fonts)), printed_height, rng)
    grid_dx, grid_dy = rng.uniform(-0.06, 0.06, 2) * cell
    stroke = 1 if rng.random() < 0.12 else 0  # faux bold

    for index in np.flatnonzero(givens):
        row, col = divmod(int(index), 9)
        digit = int(rng.integers(1, 10))
        labels[index] = digit
        left, top, right, bottom = draw.textbbox((0, 0), str(digit), font=font, stroke_width=stroke)
        cx = margin + (col + 0.5) * cell + grid_dx + rng.uniform(-0.02, 0.02) * cell
        cy = margin + (row + 0.5) * cell + grid_dy + rng.uniform(-0.02, 0.02) * cell
        draw.text((cx - (left + right) / 2, cy - (top + bottom) / 2), str(digit), font=font, fill=ink, stroke_width=stroke, stroke_fill=ink)

    empties = np.flatnonzero(~givens)
    if rng.random() < 0.12:  # pencil-mark candidates, which are not digits
        mark_font = _sized_font(str(rng.choice(fonts)), cell * rng.uniform(0.12, 0.2), rng)
        for index in rng.choice(empties, size=min(len(empties), int(rng.integers(1, 15))), replace=False):
            row, col = divmod(int(index), 9)
            for _ in range(int(rng.integers(1, 5))):
                x = margin + (col + rng.uniform(0.12, 0.7)) * cell
                y = margin + (row + rng.uniform(0.1, 0.7)) * cell
                draw.text((x, y), str(rng.integers(1, 10)), font=mark_font, fill=int(rng.integers(ink, 150)))
    if rng.random() < 0.25:  # specks and stray strokes
        for index in rng.choice(empties, size=min(len(empties), int(rng.integers(1, 8))), replace=False):
            row, col = divmod(int(index), 9)
            x = margin + (col + rng.uniform(0.15, 0.85)) * cell
            y = margin + (row + rng.uniform(0.15, 0.85)) * cell
            if rng.random() < 0.5:
                r = rng.uniform(0.01, 0.05) * cell
                draw.ellipse([x - r, y - r, x + r, y + r], fill=ink)
            else:
                length = rng.uniform(0.05, 0.22) * cell
                angle = rng.uniform(0, np.pi)
                draw.line([x, y, x + length * np.cos(angle), y + length * np.sin(angle)], fill=ink, width=int(rng.integers(1, 4)))

    array = np.asarray(canvas).astype(np.float32)
    if handwriting is not None and len(empties) and rng.random() < handwriting_rate:
        images, digit_labels = handwriting
        pen = float(rng.integers(20, int(paper * 0.62)))
        share = rng.uniform(0.1, 1.0)
        for index in empties:
            if rng.random() > share:
                continue
            row, col = divmod(int(index), 9)
            pick = int(rng.integers(0, len(images)))
            glyph = images[pick]
            ys, xs = np.nonzero(glyph > 40)
            glyph = glyph[ys.min() : ys.max() + 1, xs.min() : xs.max() + 1]
            height = cell * rng.uniform(0.4, 0.8)
            scale = height / glyph.shape[0]
            size = (max(2, round(glyph.shape[1] * scale * rng.uniform(0.85, 1.15))), max(2, round(height)))
            alpha = cv2.resize(glyph, size, interpolation=cv2.INTER_CUBIC).astype(np.float32) / 255
            alpha = np.clip((alpha - 0.35) * 4, 0, 1)
            # Room for the corners to turn into, so no stroke is cut off.
            room = int(np.ceil(0.1 * max(size)))
            alpha = cv2.copyMakeBorder(alpha, room, room, room, room, cv2.BORDER_CONSTANT, value=0)
            size = (size[0] + 2 * room, size[1] + 2 * room)
            rotation = cv2.getRotationMatrix2D((size[0] / 2, size[1] / 2), rng.uniform(-10, 10), 1)
            alpha = cv2.warpAffine(alpha, rotation, size)
            x = round(margin + (col + 0.5 + rng.uniform(-0.08, 0.08)) * cell - size[0] / 2)
            y = round(margin + (row + 0.5 + rng.uniform(-0.08, 0.08)) * cell - size[1] / 2)
            target = array[y : y + size[1], x : x + size[0]]
            target[:] = target * (1 - alpha) + pen * alpha
            labels[index] = int(digit_labels[pick])
            handwritten[index] = True

    corners = np.float32([[margin, margin], [margin + side, margin], [margin + side, margin + side], [margin, margin + side]])
    return np.clip(array, 0, 255).astype(np.uint8), corners, labels, handwritten


def photograph(rng, canvas, corners):
    """Simulates a hand-held photo of `canvas` followed by rectification with
    slightly wrong corners. Returns the 450x450 image."""
    side = rng.uniform(190, 760)  # grid size in the camera frame
    angle = np.deg2rad(rng.uniform(-12, 12))
    rotation = np.array([[np.cos(angle), -np.sin(angle)], [np.sin(angle), np.cos(angle)]])
    unit = np.float32([[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]])
    quad = (unit + rng.uniform(-0.1, 0.1, (4, 2)) * rng.uniform(0, 1)) @ rotation.T * side
    scale = side / (corners[1, 0] - corners[0, 0])
    pad = scale * corners[0, 0] * 0.9
    quad = (quad - quad.min(axis=0) + pad).astype(np.float32)
    width, height = (int(v) for v in np.ceil(quad.max(axis=0) + pad))
    border = float(np.median(canvas))
    if scale < 0.7:
        # warpPerspective has no area interpolation, so shrink first: a
        # camera pixel collects the light of everything it covers.
        full = canvas.shape[1], canvas.shape[0]
        small = max(1, round(full[0] * scale)), max(1, round(full[1] * scale))
        canvas = cv2.resize(canvas, small, interpolation=cv2.INTER_AREA)
        corners = corners * np.float32([small[0] / full[0], small[1] / full[1]])
    to_camera = cv2.getPerspectiveTransform(corners, quad)
    photo = cv2.warpPerspective(canvas, to_camera, (width, height), flags=cv2.INTER_LINEAR, borderValue=border).astype(np.float32)

    ys, xs = np.mgrid[0:height, 0:width].astype(np.float32)
    if rng.random() < 0.5:  # page curl
        amplitude = rng.uniform(0, 0.006) * side
        period = rng.uniform(0.8, 3) * side
        phase = rng.uniform(0, 2 * np.pi, 2)
        map_x = xs + amplitude * np.sin(2 * np.pi * ys / period + phase[0])
        map_y = ys + amplitude * np.sin(2 * np.pi * xs / period + phase[1])
        photo = cv2.remap(photo, map_x.astype(np.float32), map_y.astype(np.float32), cv2.INTER_LINEAR, borderValue=border)

    # Uneven lighting and a soft shadow.
    direction = rng.uniform(0, 2 * np.pi)
    ramp = (xs * np.cos(direction) + ys * np.sin(direction)) / max(width, height)
    light = 1 - rng.uniform(0, 0.45) * (ramp - ramp.min()) / (np.ptp(ramp) + 1e-6)
    if rng.random() < 0.3:
        normal = rng.uniform(0, 2 * np.pi)
        offset = rng.uniform(0.25, 0.75) * max(width, height)
        distance = xs * np.cos(normal) + ys * np.sin(normal) - offset
        softness = rng.uniform(0.01, 0.08) * side
        light *= 1 - rng.uniform(0.15, 0.5) / (1 + np.exp(-distance / softness))
    photo *= light * rng.uniform(0.6, 1.0)

    relative = side / WARPED
    sigma = rng.uniform(0, 1.9) * max(relative, 0.6) if rng.random() < 0.8 else 0
    if sigma > 0.25:
        photo = cv2.GaussianBlur(photo, (0, 0), sigma)
    if rng.random() < 0.15:  # motion blur
        length = int(rng.integers(2, max(3, int(5 * relative)) + 1))
        kernel = np.zeros((length, length), np.float32)
        if rng.random() < 0.5:
            kernel[length // 2, :] = 1 / length
        else:
            kernel[:, length // 2] = 1 / length
        photo = cv2.filter2D(photo, -1, kernel)
    if rng.random() < 0.3:  # washed out: ink barely darker than the paper
        paper_level = float(np.percentile(photo, 75))
        photo = paper_level + (photo - paper_level) * rng.uniform(0.25, 0.8)
    photo += rng.normal(0, rng.uniform(0, 7), photo.shape)
    photo = np.clip(photo, 0, 255).astype(np.uint8)
    if rng.random() < 0.5:
        quality = int(rng.integers(30, 96))
        _, encoded = cv2.imencode(".jpg", photo, [cv2.IMWRITE_JPEG_QUALITY, quality])
        photo = cv2.imdecode(encoded, cv2.IMREAD_GRAYSCALE)

    detected = quad + np.clip(rng.normal(0, 0.004, (4, 2)), -0.012, 0.012) * side
    target = np.float32([[0, 0], [WARPED, 0], [WARPED, WARPED], [0, WARPED]])
    rectify = cv2.getPerspectiveTransform(detected.astype(np.float32), target)
    return cv2.warpPerspective(photo, rectify, (WARPED, WARPED), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)


def sample(seed, fonts, handwriting, handwriting_rate=0.4):
    """One synthetic example: (450x450 uint8, 81 labels, 81 handwritten flags)."""
    rng = np.random.default_rng(seed)
    canvas, corners, labels, handwritten = render_grid(rng, fonts, handwriting, handwriting_rate)
    return photograph(rng, canvas, corners), labels, handwritten
