"""Exports ml/runs/digits.pt to packages/sudoku_vision/assets/digits.onnx and
checks that OpenCV DNN reproduces the PyTorch outputs."""

import pathlib

import cv2
import numpy as np
import torch

from model import DigitNet
from train import RUNS, load_cells

ASSET = pathlib.Path(__file__).parents[1] / "packages/sudoku_vision/assets/digits.onnx"


def main():
    model = DigitNet()
    model.load_state_dict(torch.load(RUNS / "digits.pt", map_location="cpu"))
    model.eval()
    torch.onnx.export(
        model,
        torch.zeros(1, 1, 28, 28),
        str(ASSET),
        input_names=["input"],
        output_names=["logits"],
        opset_version=13,
        dynamo=False,
    )

    crops, _ = load_cells("val")
    batch = crops[:256].astype(np.float32)[:, None] / 255
    with torch.no_grad():
        expected = model(torch.from_numpy(batch)).numpy()
    net = cv2.dnn.readNetFromONNX(str(ASSET))
    single = []
    for item in batch:
        net.setInput(item[None])
        single.append(net.forward()[0].copy())
    net.setInput(batch)
    batched = net.forward()
    for name, got in (("single", np.stack(single)), ("batched", batched)):
        worst = float(np.abs(got - expected).max())
        print(f"OpenCV {cv2.__version__} {name} vs PyTorch: max logit difference {worst:.2e}")
        assert worst < 1e-3, name
    print(f"wrote {ASSET} ({ASSET.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
