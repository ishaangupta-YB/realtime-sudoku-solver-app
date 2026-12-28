"""Measures the exported model through OpenCV DNN on the held-out splits and
writes ml/runs/metrics.json. Accuracy is end to end: a digit that the cell
extraction misses counts as an error."""

import json
import sys
import time

import cv2
import numpy as np

from export import ASSET
from fetch_data import DATA
from train import RUNS


def predict(net, crops):
    """Returns (class, confidence) per crop."""
    classes, confidences = [], []
    for start in range(0, len(crops), 1024):
        net.setInput(crops[start : start + 1024].astype(np.float32)[:, None] / 255)
        logits = net.forward()
        logits = logits - logits.max(axis=1, keepdims=True)
        probabilities = np.exp(logits) / np.exp(logits).sum(axis=1, keepdims=True)
        classes.append(probabilities.argmax(axis=1))
        confidences.append(probabilities.max(axis=1))
    return np.concatenate(classes), np.concatenate(confidences)


def evaluate(net, name):
    data = np.load(DATA / "cells" / f"{name}.npz")
    found, labels, handwritten = data["found"], data["labels"], data["handwritten"]
    predicted = np.zeros(labels.shape, np.int64)
    confidence = np.ones(labels.shape)
    predicted[found], confidence[found] = predict(net, data["crops"])
    correct = predicted == labels
    printed = (labels > 0) & ~handwritten
    written = (labels > 0) & handwritten
    empty = labels == 0

    def rate(mask):
        return {"cells": int(mask.sum()), "accuracy": float(correct[mask].mean())} if mask.any() else None

    wrong = ~correct
    return {
        "grids": int(len(labels)),
        "all_cells": rate(np.ones_like(empty)),
        "printed_digits": rate(printed),
        "handwritten_digits": rate(written),
        "empty_cells": rate(empty),
        "grids_fully_correct": float(correct.all(axis=1).mean()),
        "errors": {
            "digit_read_as_empty": int((wrong & (labels > 0) & (predicted == 0)).sum()),
            "empty_read_as_digit": int((wrong & empty).sum()),
            "digit_read_as_other_digit": int((wrong & (labels > 0) & (predicted > 0)).sum()),
            "with_confidence_at_least_0.9": int((wrong & (confidence >= 0.9)).sum()),
        },
    }


def main():
    net = cv2.dnn.readNetFromONNX(str(ASSET))
    metrics = {"opencv": cv2.__version__}
    for name in sys.argv[1:] or ["test_printed", "test_handwritten"]:
        metrics[name] = evaluate(net, name)

    blob = np.random.default_rng(0).random((81, 1, 28, 28), np.float32)
    net.setInput(blob)
    net.forward()
    start = time.perf_counter()
    for _ in range(200):
        net.setInput(blob)
        net.forward()
    metrics["python_forward_81_cells_ms"] = (time.perf_counter() - start) / 200 * 1000

    RUNS.mkdir(exist_ok=True)
    (RUNS / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
    print(json.dumps(metrics, indent=2))


if __name__ == "__main__":
    main()
