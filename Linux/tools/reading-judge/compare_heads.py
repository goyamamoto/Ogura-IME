"""Compares the two-head ONNX judge with the Core ML models it stands for (macOS only), on pairs of readings (a pairs
file: kind, keys, right reading, wrong reading, word). For each head: how far the scores are apart, and in how many
pairs the two order the readings the same way. ONNX gets the tokens as they are (the Linux server's way), Core ML 64
tokens with padding (the Mac's way). The Mac's capital head is capital.mlmodelc beside model.mlmodelc when the folder
has it, else model.mlmodelc's second output.

    compare_heads.py <model dir (tokenizer)> <judge.onnx> <Core ML judge folder (model.mlmodelc)> <pairs.tsv>...
"""
import os
import sys

import coremltools as ct
import numpy as np
import onnxruntime as ort
from transformers import AutoTokenizer

model_dir, onnx_path, core_dir = sys.argv[1:4]
pairs = []
for path in sys.argv[4:]:
    pairs += [line.rstrip("\n").split("\t")[2:4] for line in open(path, encoding="utf-8") if line.strip()]
tokenizer = AutoTokenizer.from_pretrained(model_dir)
options = ort.SessionOptions()
options.intra_op_num_threads = 4
session = ort.InferenceSession(onnx_path, options, providers=["CPUExecutionProvider"])
core = ct.models.CompiledMLModel(f"{core_dir}/model.mlmodelc", compute_units=ct.ComputeUnit.CPU_AND_NE)
capital = ct.models.CompiledMLModel(f"{core_dir}/capital.mlmodelc", compute_units=ct.ComputeUnit.CPU_AND_NE) if os.path.isdir(f"{core_dir}/capital.mlmodelc") else core
heads = ("score", "score_alone")
by_head = {"score": core, "score_alone": capital}


def scored(reading):
    ids = tokenizer(reading, return_tensors="np")
    if ids["input_ids"].shape[1] > 64:
        ids = {k: np.concatenate([v[:, :1], v[:, -63:]], axis=1) for k, v in ids.items()}
    onnx = session.run(list(heads), {"input_ids": ids["input_ids"].astype(np.int64), "attention_mask": ids["attention_mask"].astype(np.int64)})
    fixed = tokenizer(reading, padding="max_length", max_length=64, truncation=True, return_tensors="np")
    inputs = {k: fixed[k].astype(np.int32) for k in ("input_ids", "attention_mask")}
    return [float(np.ravel(o)[0]) for o in onnx], [float(np.ravel(by_head[h].predict(inputs)[h])[0]) for h in heads]


apart = {h: [] for h in heads}
same = {h: 0 for h in heads}
for right, wrong in pairs:
    (o_right, m_right), (o_wrong, m_wrong) = scored(right), scored(wrong)
    for index, head in enumerate(heads):
        apart[head] += [abs(o_right[index] - m_right[index]), abs(o_wrong[index] - m_wrong[index])]
        same[head] += (o_right[index] > o_wrong[index]) == (m_right[index] > m_wrong[index])
for head in heads:
    a = np.array(apart[head])
    print(f"{head}: {len(pairs)} pairs; |ONNX - Core ML| mean {a.mean():.4f}, 99th percentile {np.percentile(a, 99):.4f}, largest {a.max():.4f}; order the same in {same[head]} of {len(pairs)}")
