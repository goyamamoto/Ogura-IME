"""Compares the ONNX judge with the Core ML package it stands for (macOS only), on the readings of a file (one a line).

    compare_coreml.py <model dir> <judge.onnx> <judge.mlpackage (64 tokens)> <readings.txt> [--int8 <judge-int8.onnx>]
"""
import sys
import time

import coremltools as ct
import numpy as np
import onnxruntime as ort
from transformers import AutoTokenizer

model_dir, onnx_path, package, readings_path = sys.argv[1:5]
paths = {"onnx": onnx_path}
if "--int8" in sys.argv:
    paths["int8"] = sys.argv[sys.argv.index("--int8") + 1]
tokenizer = AutoTokenizer.from_pretrained(model_dir)
readings = [line.rstrip("\n") for line in open(readings_path, encoding="utf-8") if line.strip()]
options = ort.SessionOptions()
options.intra_op_num_threads = 4
sessions = {name: ort.InferenceSession(path, options, providers=["CPUExecutionProvider"]) for name, path in paths.items()}
core = ct.models.MLModel(package, compute_units=ct.ComputeUnit.CPU_AND_NE)
scores = {name: [] for name in ["coreml"] + list(paths)}
times = {name: 0.0 for name in scores}
for reading in readings:
    fixed = tokenizer(reading, padding="max_length", max_length=64, truncation=True, return_tensors="np")
    start = time.perf_counter()
    value = core.predict({k: fixed[k].astype(np.int32) for k in ("input_ids", "attention_mask")})["score"]
    times["coreml"] += time.perf_counter() - start
    scores["coreml"].append(float(np.ravel(value)[0]))
    free = tokenizer(reading, truncation=True, max_length=64, return_tensors="np")
    for name, session in sessions.items():
        start = time.perf_counter()
        value = session.run(["score"], {k: free[k].astype(np.int64) for k in ("input_ids", "attention_mask")})[0]
        times[name] += time.perf_counter() - start
        scores[name].append(float(value[0]))
base = np.array(scores["coreml"])
print(f"{len(readings)} readings; Core ML {1000 * times['coreml'] / len(readings):.2f} ms each")
for name in paths:
    other = np.array(scores[name])
    difference = np.abs(other - base)
    # The checks use differences of scores of two readings of the same keys; here, neighbouring lines
    pairs = np.abs((other[::2][:len(other) // 2] - other[1::2][:len(other) // 2]) - (base[::2][:len(base) // 2] - base[1::2][:len(base) // 2]))
    print(f"{name}: {1000 * times[name] / len(readings):.2f} ms each; difference from Core ML: mean {difference.mean():.4f}, "
          f"99th {np.percentile(difference, 99):.4f}, most {difference.max():.4f}; of pair differences: mean {pairs.mean():.4f}, most {pairs.max():.4f}")
