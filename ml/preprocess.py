"""Cell extraction from the 450x450 rectified grid.

This is the reference for `cell_extractor.dart` in sudoku_vision, which must
stay step-for-step identical: the model is trained on what this produces.
"""

import cv2
import numpy as np

WARPED = 450
CELL = 50
INPUT = 28
BOX = 20  # the glyph is scaled so its longer side is BOX, as in MNIST

BACKGROUND_KERNEL = 21
INK_PERCENT = 85  # ink is at most this share of the paper brightness
# On a washed-out photo nothing is that dark. The darkest pixels, which are
# grid lines and ink, then set the scale: ink is whatever lies at least this
# share of the way from paper to them.
DARK_PERCENTILE = 3
INK_DEPTH_PERCENT = 28
LINE_RUN = 47  # a straight run this long is grid line: digits are smaller
MAX_SPAN = 60  # wider or taller than this is grid line, not a digit
# A glyph's longer and shorter side. Not height and width: the page may lie
# sideways in the frame.
MIN_LONG, MAX_LONG = 13, 46
MIN_SHORT, MAX_SHORT = 3, 44
MIN_AREA = 20
MAX_CENTRE_OFFSET = 14
FRAGMENT_MARGIN = 4
FRAGMENT_MIN_AREA = 4
CELL_INSET = 3
SQUARE = np.ones((3, 3), np.uint8)


def flatten(warped):
    """The image with lighting divided out, and its paper level."""
    blurred = cv2.GaussianBlur(warped, (3, 3), 0)
    kernel = cv2.getStructuringElement(
        cv2.MORPH_RECT, (BACKGROUND_KERNEL, BACKGROUND_KERNEL)
    )
    background = cv2.morphologyEx(
        blurred, cv2.MORPH_CLOSE, kernel, borderType=cv2.BORDER_REPLICATE
    )
    flat = cv2.divide(blurred, background, scale=255)
    # Paper is most of the image, so the median is the paper level.
    return flat, level(flat, (flat.size - 1) // 2)


def level(flat, rank):
    """The gray level of the pixel `rank` places from the darkest."""
    return int(np.partition(flat.ravel(), rank)[rank])


def binarize(flat, paper):
    """Ink mask (255 = ink) that is independent of lighting and contrast.

    Otsu is not used: with heavy grid lines it splits lines from everything
    else.
    """
    dark = level(flat, (flat.size - 1) * DARK_PERCENTILE // 100)
    threshold = max(paper * INK_PERCENT // 100, paper - (paper - dark) * INK_DEPTH_PERCENT // 100)
    _, ink = cv2.threshold(flat, threshold, 255, cv2.THRESH_BINARY_INV)
    return ink


def remove_grid_lines(ink):
    """Erases long straight runs, so a digit touching a line survives."""
    horizontal = cv2.getStructuringElement(cv2.MORPH_RECT, (LINE_RUN, 1))
    vertical = cv2.getStructuringElement(cv2.MORPH_RECT, (1, LINE_RUN))
    replicate = {"borderType": cv2.BORDER_REPLICATE}
    lines = cv2.bitwise_or(
        cv2.morphologyEx(ink, cv2.MORPH_OPEN, horizontal, **replicate),
        cv2.morphologyEx(ink, cv2.MORPH_OPEN, vertical, **replicate),
    )
    square = cv2.getStructuringElement(cv2.MORPH_RECT, (3, 3))
    lines = cv2.dilate(lines, square, **replicate)
    return cv2.bitwise_and(ink, cv2.bitwise_not(lines))


def extract_cells(warped):
    """Returns 81 crops as uint8 [81, 28, 28] and a bool [81] 'has ink' mask.

    A cell without a digit-sized blob near its centre gives an all-zero crop.
    A crop is the glyph's darkness, brightest where the ink is darkest.
    """
    assert warped.shape == (WARPED, WARPED) and warped.dtype == np.uint8
    flat, paper = flatten(warped)
    ink = remove_grid_lines(binarize(flat, paper))
    count, labels, stats, _ = cv2.connectedComponentsWithStats(
        ink, connectivity=8, ltype=cv2.CV_32S
    )
    main = [-1] * 81
    main_area = [0] * 81
    per_cell = [[] for _ in range(81)]
    for label in range(1, count):
        x, y, w, h, area = (int(v) for v in stats[label])
        if w > MAX_SPAN or h > MAX_SPAN or area < FRAGMENT_MIN_AREA:
            continue
        # Twice the centre, to stay in integers.
        cx2, cy2 = 2 * x + w, 2 * y + h
        col, row = min(cx2 // (2 * CELL), 8), min(cy2 // (2 * CELL), 8)
        cell = row * 9 + col
        per_cell[cell].append(label)
        dx2 = abs(cx2 - (2 * col + 1) * CELL)
        dy2 = abs(cy2 - (2 * row + 1) * CELL)
        if (
            MIN_LONG <= max(w, h) <= MAX_LONG
            and MIN_SHORT <= min(w, h) <= MAX_SHORT
            and area >= MIN_AREA
            and dx2 <= 2 * MAX_CENTRE_OFFSET
            and dy2 <= 2 * MAX_CENTRE_OFFSET
            and area > main_area[cell]
        ):
            main[cell], main_area[cell] = label, area

    crops = np.zeros((81, INPUT, INPUT), np.uint8)
    found = np.zeros(81, bool)
    for cell in range(81):
        if main[cell] < 0:
            continue
        found[cell] = True
        row, col = divmod(cell, 9)
        x0, y0, w, h, _ = (int(v) for v in stats[main[cell]])
        x1, y1 = x0 + w, y0 + h
        # Pull in broken-off pieces of the same glyph: anything inside the
        # cell that lies within FRAGMENT_MARGIN of what is already chosen.
        left, right = col * CELL + CELL_INSET, (col + 1) * CELL - CELL_INSET
        top, bottom = row * CELL + CELL_INSET, (row + 1) * CELL - CELL_INSET
        chosen = [main[cell]]
        grew = True
        while grew:
            grew = False
            for label in per_cell[cell]:
                if label in chosen:
                    continue
                x, y, w, h, _ = (int(v) for v in stats[label])
                if (
                    x >= left
                    and y >= top
                    and x + w <= right
                    and y + h <= bottom
                    and x <= x1 + FRAGMENT_MARGIN
                    and x + w >= x0 - FRAGMENT_MARGIN
                    and y <= y1 + FRAGMENT_MARGIN
                    and y + h >= y0 - FRAGMENT_MARGIN
                ):
                    chosen.append(label)
                    grew = True
                    x0, y0 = min(x0, x), min(y0, y)
                    x1, y1 = max(x1, x + w), max(y1, y + h)
        region = labels[y0:y1, x0:x1]
        # The glyph keeps its gray levels: a blurred digit thresholds to a
        # blob, but its darkness still shows the strokes. The mask, grown by
        # one pixel to keep the soft edge, cuts away neighbours and lines.
        mask = cv2.dilate(np.isin(region, chosen).astype(np.uint8), SQUARE)
        darkness = np.maximum(paper - flat[y0:y1, x0:x1].astype(np.int32), 0) * mask
        glyph = (darkness * 255 // darkness.max()).astype(np.uint8)
        crops[cell] = fit_to_input(glyph)
    return crops, found


def fit_to_input(glyph):
    h, w = glyph.shape
    longer = max(w, h)
    new_w = max(1, (w * BOX + longer // 2) // longer)
    new_h = max(1, (h * BOX + longer // 2) // longer)
    interpolation = cv2.INTER_AREA if longer > BOX else cv2.INTER_LINEAR
    scaled = cv2.resize(glyph, (new_w, new_h), interpolation=interpolation)
    out = np.zeros((INPUT, INPUT), np.uint8)
    ox, oy = (INPUT - new_w) // 2, (INPUT - new_h) // 2
    out[oy : oy + new_h, ox : ox + new_w] = scaled
    return out
