"""Rebuild SudokuDigits.bin using Python 3.10+ and NumPy.

Download https://archive.ics.uci.edu/static/public/81/pen+based+recognition+of+handwritten+digits.zip
(SHA256 1e02bea023613c2b11c9492f6f34caf975420455934f3527d270cee9a1f03b64).
Extract pendigits-orig.{tra,tes}.Z and uncompress both with gzip -d.
Run python tools/train_digits.py path/to/extracted/files from the repository root.
See SudokuDigits-LICENSE.txt for attribution. No training data ships in the app.
"""

import os
import re
import sys
from pathlib import Path

os.environ["OPENBLAS_NUM_THREADS"] = "1"
import numpy as np

MODEL = Path("InkMind.swiftpm/Sources/Resources/SudokuDigits.bin")
rng = np.random.default_rng(4137)

# Extra pen styles such as a serif on 1, an open 4 and a crossed 7.
# Class 0 is rejected in the game. Include some non-digits too.
EXTRA = [
    (1, [[5, 0, 5, 10]]),
    (1, [[2, 4, 6, 0, 6, 10], [3, 10, 9, 10]]),
    (1, [[1, 5, 6, 0, 6, 10]]),
    (2, [[1, 3, 2, 1, 4, 0, 6, 0, 8, 2, 7, 4, 1, 10, 8, 10]]),
    (3, [[1, 0, 8, 0, 4, 4, 7, 5, 8, 7, 7, 9, 4, 10, 1, 9]]),
    (4, [[1, 0, 1, 6, 7, 6], [7, 0, 7, 10]]),
    (4, [[6, 0, 0, 7, 8, 7], [6, 0, 6, 10]]),
    (4, [[4, 0, 0, 6, 8, 6], [6, 3, 6, 10]]),
    (5, [[2, 0, 1, 5, 4, 4, 7, 5, 7, 8, 5, 10, 2, 10, 0, 9], [2, 0, 7, 0]]),
    (6, [[6, 0, 3, 2, 1, 5, 1, 8, 3, 10, 6, 10, 7, 8, 7, 6, 5, 5, 3, 5, 1, 7]]),
    (7, [[1, 0, 8, 0, 3, 10], [2, 5, 8, 5]]),
    (7, [[1, 2, 1, 0, 8, 0, 3, 10]]),
    (7, [[1, 0, 8, 0, 3, 10]]),
    (8, [[4, 5, 1, 3, 2, 1, 4, 0, 6, 1, 7, 3, 4, 5, 1, 7, 1, 9, 4, 10, 7, 9, 7, 7, 4, 5]]),
    (9, [[7, 2, 5, 0, 2, 0, 1, 2, 1, 4, 3, 5, 5, 5, 7, 3, 7, 0, 7, 10]]),
    (9, [[7, 2, 5, 0, 2, 0, 1, 2, 1, 4, 3, 5, 5, 5, 7, 3, 7, 1, 7, 6, 6, 8, 4, 10, 1, 10]]),
    (0, [[1, 1, 9, 9], [9, 1, 1, 9]]),
    (0, [[0, 5, 10, 5], [5, 0, 5, 10]]),
    (0, [[0, 4, 4, 10, 9, 0]]),
]


def read(path):
    examples = []
    for segment in path.read_text("ascii").split(".SEGMENT DIGIT")[1:]:
        digit = int(segment.split('"')[1])
        strokes = []
        for raw in re.findall(r"\.PEN_DOWN(.*?)\.PEN_UP", segment, re.S):
            points = np.fromstring(raw, sep=" ", dtype=np.float32).reshape(-1, 2)
            points[:, 1] *= -1  # UIKit's Y axis points down.
            strokes.append(points)
        examples.append((digit, strokes))
    return examples


def segments(examples):
    labels = []
    lines = []
    for digit, strokes in examples:
        labels.append(digit)
        points = [np.asarray(s, dtype=np.float32).reshape(-1, 2) for s in strokes]
        lines.append(np.concatenate([np.stack((p[:-1], p[1:]), axis=1) for p in points]))
    ids = np.repeat(np.arange(len(lines)), [len(g) for g in lines])
    return np.concatenate(lines), ids, np.asarray(labels)


def raster(batch, augment=False):
    """Match SudokuDigits.swift. Normalize a whole digit, never connect pen lifts."""
    lines, ids, labels = batch
    n = len(labels)
    if augment:
        shear = rng.normal(0, [0.12, 0.085], (n, 2)).clip(-0.3, 0.3)
        scale = rng.uniform(0.82, 1.18, (n, 2))
        lines = lines * scale[ids, None] + lines[:, :, ::-1] * shear[ids, None]
    low = np.full((n, 2), np.inf)
    high = -low
    np.minimum.at(low, ids, lines.min(axis=1))
    np.maximum.at(high, ids, lines.max(axis=1))
    factor = 12 / (high - low).max(axis=1)
    centered = (lines - (low + high)[ids, None] * 0.5) * factor[ids, None, None] + 7.5
    start = centered[:, 0]
    delta = centered[:, 1] - start
    steps = np.maximum(1, np.ceil(np.linalg.norm(delta, axis=1) * 3).astype(int))
    segment = np.repeat(np.arange(len(steps)), steps + 1)
    first = np.cumsum(steps + 1) - steps - 1
    fraction = (np.arange(len(segment)) - first[segment]) / steps[segment]
    x, y = (start[segment] + delta[segment] * fraction[:, None]).T
    image = np.zeros((n, 256), dtype=np.float32)
    offset = 256 * ids[segment]
    cx = np.floor(x + 0.5).astype(int)
    cy = np.floor(y + 0.5).astype(int)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            px = cx + dx
            py = cy + dy
            intensity = 1.35 - np.sqrt((x - px) ** 2 + (y - py) ** 2)
            np.maximum.at(image.ravel(), offset + 16 * py + px, intensity)
    return image.clip(0, 1)


def train(x, y):
    def weight(inputs, outputs):
        return rng.normal(0, np.sqrt(2 / inputs), (inputs, outputs)).astype(np.float32)

    params = [weight(256, 96), np.zeros(96, "f"), weight(96, 10), np.zeros(10, "f")]
    w1, b1, w2, b2 = params
    m = [np.zeros_like(p) for p in params]
    v = [np.zeros_like(p) for p in params]
    step = 0
    for epoch in range(28):
        order = rng.permutation(len(y))
        rate = 0.0025 if epoch < 20 else 0.0007
        for start in range(0, len(y), 256):
            step += 1
            rows = order[start:start + 256]
            hidden = np.maximum(0, x[rows] @ w1 + b1)
            mask = rng.random(hidden.shape) > 0.15
            output = (hidden * mask) @ w2 + b2
            errors = np.exp(output - output.max(axis=1, keepdims=True))
            errors /= errors.sum(axis=1, keepdims=True)
            errors[np.arange(len(rows)), y[rows]] -= 1
            errors /= len(rows)
            grad = (errors @ w2.T) * mask * (hidden > 0)
            gradients = [x[rows].T @ grad, grad.sum(axis=0),
                         (hidden * mask).T @ errors, errors.sum(axis=0)]
            for i, g in enumerate(gradients):
                m[i] = 0.9 * m[i] + 0.1 * g
                v[i] = 0.999 * v[i] + 0.001 * g * g
                alpha = rate * np.sqrt(1 - 0.999**step) / (1 - 0.9**step)
                params[i] -= alpha * m[i] / (np.sqrt(v[i]) + 1e-8)
    return params


def evaluate(data, params):
    w1, b1, w2, b2 = params
    output = np.maximum(0, raster(data) @ w1 + b1) @ w2 + b2
    probs = np.exp((output - output.max(axis=1, keepdims=True)) / 1.5)
    probs /= probs.sum(axis=1, keepdims=True)
    labels = data[2]
    best = probs.argmax(axis=1)
    valid = labels > 0
    auto = valid & (best > 0) & (probs.max(axis=1) >= 0.72)
    print("Nonzero test digits:", valid.sum(), "correct:", ((best == labels) & valid).sum())
    print("At 0.72:", auto.sum(), "confident,", ((best == labels) & auto).sum(), "correct")
    print("Zeros identified:", (best[~valid] == 0).sum(), "of", (~valid).sum())


def main(directory):
    batch = segments(read(directory / "pendigits-orig.tra") + EXTRA * 36)
    x = np.concatenate([raster(batch, i > 0) for i in range(7)])
    weights = train(x, np.tile(batch[2], 7))
    with MODEL.open("wb") as target:
        target.write(b"IMD1")
        for p in weights:
            target.write(p.T.astype("<f4").tobytes())
    evaluate(segments(read(directory / "pendigits-orig.tes")), weights)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
