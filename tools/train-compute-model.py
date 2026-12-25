#!/usr/bin/env python3
"""Train the tiny built-in sentiment classifier for Flux Compute's `ai` job.

This is a small logistic-regression model over hashed word features. It is
deliberately tiny (a few kilobytes) so an iPad 5 with 2 GB RAM can cache it
and run it in WebAssembly. It is not an LLM; see docs/flux-compute.md for why
larger browser models are not included.

Run: python3 tools/train-compute-model.py

Writes rootfs/usr/share/flux/compute/model.json. The tokenizer and FNV-1a
hashing here must match jobops.py (host) and web/jobs.js (worker).
"""
from __future__ import annotations

import hashlib
import json
import math
import re
from pathlib import Path

FEATURES = 2048
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "rootfs/usr/share/flux/compute/model.json"

POSITIVE = [
    "I love this app", "This is great", "Works perfectly", "Very fast and reliable",
    "The update made my phone better", "Excellent service", "Friendly and helpful staff",
    "The battery life is amazing", "Fast shipping and good quality", "Highly recommended",
    "Easy to use and looks nice", "The new feature is awesome", "Everything works well now",
    "Great value for the money", "The screen is bright and clear", "Smooth performance all day",
    "I am very happy with this purchase", "The setup was simple and quick", "Brilliant result",
    "The sound quality is wonderful", "My favourite tool", "Saved me a lot of time",
    "Simple, clean and fast", "The camera takes beautiful photos", "No problems at all",
    "Best purchase this year", "The app feels polished and responsive", "Support fixed my issue quickly",
    "A joy to use", "The design is lovely", "Excellent build quality", "It just works",
    "Superb speed and stability", "Very satisfied with the result", "The interface is intuitive",
    "Great job on the new version", "The keyboard feels nice", "It is light and quiet",
    "Battery charges quickly", "Clear instructions and easy setup", "Fantastic experience",
    "I recommend it to everyone", "The pages load instantly", "Nice and responsive",
    "Good performance, low memory use", "The result is accurate", "That made my day better",
    "Well made and dependable", "The video quality is superb", "This tool is useful",
    "Great sound and clear calls", "Fast, stable and simple", "The screen looks gorgeous",
    "Very good and worth it", "I enjoy using it every day", "Great app for daily work",
]

NEGATIVE = [
    "I hate this app", "This is terrible", "It crashes all the time", "Very slow and unreliable",
    "The update broke my phone", "Awful service", "Rude and unhelpful staff",
    "The battery drains so fast", "Slow shipping and poor quality", "Do not buy this",
    "Hard to use and looks bad", "The new feature is useless", "Nothing works anymore",
    "A waste of money", "The screen is dim and blurry", "Laggy performance all day",
    "I am very unhappy with this purchase", "The setup was confusing and slow", "Terrible result",
    "The sound quality is awful", "My least favourite tool", "Wasted a lot of time",
    "Complex, messy and slow", "The camera takes blurry photos", "Problems everywhere",
    "Worst purchase this year", "The app feels clunky and sluggish", "Support ignored my issue",
    "A pain to use", "The design is ugly", "Poor build quality", "It keeps freezing",
    "Bad speed and crashes", "Very disappointed with the result", "The interface is confusing",
    "Bad job on the new version", "The keyboard feels broken", "It is heavy and loud",
    "Battery charges very slowly", "Unclear instructions and hard setup", "Horrible experience",
    "I would not recommend it", "The pages load slowly", "Unresponsive and janky",
    "Bad performance and high memory use", "The result is wrong", "That made my day worse",
    "Badly made and broken", "The video quality is terrible", "This tool is useless",
    "Poor sound and dropped calls", "Slow, unstable and messy", "The screen looks washed out",
    "Very bad and not worth it", "I regret installing it", "Bad app for daily work",
]

# Held-out sentences used only to report accuracy in the model file.
TEST = [
    ("The app is fast and easy to use", 1),
    ("It crashes every time I open it", 0),
    ("Great battery life and a lovely screen", 1),
    ("The update is slow and broken", 0),
    ("Helpful support solved my problem quickly", 1),
    ("A terrible experience and a waste of money", 0),
]


def tokens(text: str) -> list[str]:
    return re.findall(r"[a-z0-9']+", text.lower())


def features(text: str) -> dict[int, float]:
    vec: dict[int, float] = {}
    for tok in tokens(text):
        h = 2166136261
        for b in tok.encode("utf-8"):
            h ^= b
            h = (h * 16777619) & 0xFFFFFFFF
        bucket = h % FEATURES
        sign = 1.0 if (h >> 31) == 0 else -1.0
        vec[bucket] = vec.get(bucket, 0.0) + sign
    return vec


def sigmoid(x: float) -> float:
    if x < -30:
        return 0.0
    if x > 30:
        return 1.0
    return 1.0 / (1.0 + math.exp(-x))


def train():
    data = [(features(s), 1.0) for s in POSITIVE] + [(features(s), 0.0) for s in NEGATIVE]
    n = len(data)
    weights = [0.0] * FEATURES
    bias = 0.0
    lr = 0.25
    l2 = 0.0004
    epochs = 600
    for _ in range(epochs):
        grad = [0.0] * FEATURES
        gbias = 0.0
        for vec, y in data:
            score = bias + sum(weights[b] * v for b, v in vec.items())
            err = sigmoid(score) - y
            gbias += err
            for b, v in vec.items():
                grad[b] += err * v
        for b in range(FEATURES):
            if grad[b] or weights[b]:
                weights[b] -= lr * (grad[b] / n + l2 * weights[b])
        bias -= lr * gbias / n
    train_ok = 0
    for vec, y in data:
        score = bias + sum(weights[b] * v for b, v in vec.items())
        train_ok += int((score >= 0) == (y >= 0.5))
    test_ok = 0
    test_results = []
    for text, y in TEST:
        vec = features(text)
        score = bias + sum(weights[b] * v for b, v in vec.items())
        pred = 1 if score >= 0 else 0
        test_ok += int(pred == y)
        test_results.append({"text": text, "want": y, "got": pred, "score": round(score, 4)})
    weights_r = [round(w, 6) for w in weights]
    model = {
        "name": "flux-sentiment-tiny",
        "version": "1.0.0",
        "labels": ["negative", "positive"],
        "features": FEATURES,
        "bias": round(bias, 6),
        "weights": weights_r,
        "train_examples": n,
        "train_accuracy": round(train_ok / n, 3),
        "test_accuracy": round(test_ok / len(TEST), 3),
    }
    canonical = json.dumps({k: model[k] for k in ("version", "features", "bias", "weights")}, sort_keys=True, separators=(",", ":"))
    model["sha256"] = hashlib.sha256(canonical.encode("utf-8")).hexdigest()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(model, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {OUT}: {len(weights_r)} weights, train acc {model['train_accuracy']}, held-out acc {model['test_accuracy']}")
    for r in test_results:
        print(f"  want={r['want']} got={r['got']} score={r['score']:+.3f}  {r['text']}")


if __name__ == "__main__":
    train()
