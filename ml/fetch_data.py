"""Downloads training inputs into ml/data/ (not committed).

Fonts come from a pinned commit of github.com/google/fonts (OFL, Apache 2.0
or UFL; the licence file sits beside each font upstream). MNIST is fetched
through torchvision.
"""

import pathlib
import sys
import subprocess
import urllib.parse
import urllib.request

from torchvision.datasets import MNIST

GOOGLE_FONTS_COMMIT = "d50d12f162efc7bde4ce60f64b03949c56c9f317"
SUDOKU_DATASET = "https://github.com/wichtounet/sudoku_dataset"
SUDOKU_DATASET_COMMIT = "0db6de036b80b4e8e4574abe6e15026331bd5c2c"
ROOT = pathlib.Path(__file__).parent
DATA = ROOT / "data"


def manifest():
    """Yields (role, upstream path) for every font in the manifest."""
    for line in (ROOT / "fonts_manifest.txt").read_text().splitlines():
        role, path = line.split(" ", 1)
        yield role, path


def font_file(path):
    return DATA / "fonts" / path


def main():
    missing = 0
    for _, path in manifest():
        dest = font_file(path)
        if dest.exists():
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        url = (
            "https://raw.githubusercontent.com/google/fonts/"
            f"{GOOGLE_FONTS_COMMIT}/{urllib.parse.quote(path)}"
        )
        try:
            urllib.request.urlretrieve(url, dest)
        except Exception as error:  # noqa: BLE001
            missing += 1
            print(f"failed {path}: {error}", file=sys.stderr)
    MNIST(DATA / "mnist", train=True, download=True)
    MNIST(DATA / "mnist", train=False, download=True)
    photos = DATA / "sudoku_dataset"
    if not photos.exists():
        subprocess.run(["git", "clone", "--quiet", SUDOKU_DATASET, str(photos)], check=True)
    subprocess.run(["git", "checkout", "--quiet", SUDOKU_DATASET_COMMIT], cwd=photos, check=True)
    if missing:
        sys.exit(f"{missing} fonts failed to download")
    print("data ready")


if __name__ == "__main__":
    main()
